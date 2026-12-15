package firetv

import (
	"bytes"
	"encoding/xml"
	"errors"
	"io"
	"regexp"
	"strconv"
	"strings"
)

func prefix(s string, n int) string {
	r := []rune(s)
	return string(r[:min(n, len(r))])
}

func parseUI(data []byte) (Result, error) {
	return scanUI(data, nil)
}

type uiFrame struct {
	hidden, clickable, focused, ambiguous bool
	id, label, child                      string
	detail                                Result
}

// Do not borrow a label from another button or choose between distinct labels.
func (p *uiFrame) addChild(f uiFrame) {
	if f.clickable || f.focused || f.ambiguous {
		p.ambiguous = true
		return
	}
	for _, candidate := range []string{f.label, f.child} {
		if candidate == "" {
			continue
		}
		if p.child != "" && p.child != candidate {
			p.ambiguous = true
		}
		p.child = candidate
	}
}

// Visit full labels before the JSON size limits are applied.
func scanUI(data []byte, visit func(id, label string, focused bool)) (Result, error) {
	start, end := bytes.Index(data, []byte("<hierarchy")), bytes.Index(data, []byte("</hierarchy>"))
	if start < 0 || end < start {
		return nil, errors.New("no_ui")
	}
	decoder := xml.NewDecoder(bytes.NewReader(data[start : end+len("</hierarchy>")]))
	ui := Result{"package": nil, "focus": nil}
	labels := []Result{}
	v := vieraUI{map[int]Result{}, map[string]string{}}
	count := 0
	var stack []uiFrame
	for {
		token, err := decoder.Token()
		if err == io.EOF {
			break
		}
		if err != nil {
			return nil, err
		}
		if end, ok := token.(xml.EndElement); ok && end.Name.Local == "node" {
			f := stack[len(stack)-1]
			stack = stack[:len(stack)-1]
			if f.hidden {
				continue
			}
			if f.focused {
				if f.label == "" && f.clickable && !f.ambiguous && f.child != "" {
					f.label = f.child
					f.detail["text"] = prefix(f.label, 300)
					f.detail["text_source"] = "descendant"
				}
				ui["focus"] = f.detail
				if visit != nil {
					visit(f.id, f.label, true)
				}
			}
			if len(stack) > 0 {
				stack[len(stack)-1].addChild(f)
			}
			continue
		}
		node, ok := token.(xml.StartElement)
		if !ok || node.Name.Local != "node" {
			continue
		}
		a := map[string]string{}
		for _, attr := range node.Attr {
			a[attr.Name.Local] = attr.Value
		}
		if count == 0 {
			if pkg, ok := a["package"]; ok {
				ui["package"] = pkg
			}
		}
		count++
		if a["password"] == "true" || a["visible-to-user"] == "false" || (len(stack) > 0 && stack[len(stack)-1].hidden) {
			stack = append(stack, uiFrame{hidden: true})
			continue
		}
		id := a["resource-id"]
		id = id[strings.LastIndexByte(id, '/')+1:]
		label := a["text"]
		if label == "" {
			label = a["content-desc"]
		}
		focused := a["focused"] == "true"
		if visit != nil && !focused {
			visit(id, label, false)
		}
		selected := a["selected"] == "true"
		detail := Result{"id": id, "text": prefix(label, 300), "bounds": a["bounds"], "selected": selected}
		stack = append(stack, uiFrame{clickable: a["clickable"] == "true", focused: focused, id: id, label: label, detail: detail})
		if label != "" {
			if len(labels) < 80 {
				labels = append(labels, detail)
			}
			v.add(id, label, a["bounds"], selected)
		}
	}
	if count == 0 {
		return nil, errors.New("empty_ui")
	}
	ui["count"] = count
	ui["labels"] = labels
	v.fill(ui)
	return ui, nil
}

var (
	window      = regexp.MustCompile(`mCurrentFocus=.*? u\d+ ([^/\s]+)/([^}\s]+)`)
	resumed     = regexp.MustCompile(`mResumedActivity:.*? u\d+ ([^/\s]+)/([^}\s]+)`)
	packages    = regexp.MustCompile(`(?m)^\s*package=`)
	active      = regexp.MustCompile(`(?m)^\s*active=true\s*$`)
	playback    = regexp.MustCompile(`PlaybackState .*?state=(\d+).*?position=(-?\d+).*?speed=([-.\d]+)`)
	description = regexp.MustCompile(`metadata: .*?description=(.*)`)
)

func media(raw, pkg string) []Result {
	items := []Result{}
	for _, block := range packages.Split(raw, -1)[1:] {
		name, _, _ := strings.Cut(block, "\n")
		name = strings.TrimSpace(name)
		if name == "" || (pkg != "" && name != pkg) || !active.MatchString(block) {
			continue
		}
		item := Result{"state": "unknown"}
		if pkg == "" {
			item["package"] = name
		}
		if m := playback.FindStringSubmatch(block); m != nil {
			code, e1 := strconv.Atoi(m[1])
			pos, e2 := strconv.ParseInt(m[2], 10, 64)
			speed, e3 := strconv.ParseFloat(m[3], 64)
			if e1 == nil && e2 == nil && e3 == nil {
				item["code"], item["position_ms"], item["speed"] = code, pos, speed
				if state := map[int]string{1: "stopped", 2: "paused", 3: "playing", 6: "buffering"}[code]; state != "" {
					item["state"] = state
				}
			}
		}
		if m := description.FindStringSubmatch(block); m != nil && !strings.HasPrefix(m[1], "null") {
			item["description"] = prefix(m[1], 300)
		}
		items = append(items, item)
	}
	return items
}

func status(raw string) (Result, error) {
	w, a := window.FindStringSubmatch(raw), resumed.FindStringSubmatch(raw)
	out := Result{"source": "window", "resumed": nil}
	if a != nil {
		out["resumed"] = a[1]
	}
	if w == nil {
		w = a
		out["source"] = "activity"
	}
	if w == nil {
		return nil, errors.New("foreground unknown")
	}
	out["package"], out["activity"], out["media"] = w[1], w[2], media(raw, w[1])
	return out, nil
}
