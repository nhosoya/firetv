package firetv

import (
	"errors"
	"regexp"
	"strings"
)

var youtubeID = regexp.MustCompile(`^[a-zA-Z0-9_-]{11}$`)
var netflixID = regexp.MustCompile(`^[1-9][0-9]{0,11}$`)

// The caller supplies only an ID. Never interpolate an arbitrary URI or component.
func prepareLink(cmd string, args []string) (step, error) {
	if len(args) != 1 {
		return step{}, errors.New("expected youtube:VIDEO_ID, netflix:TITLE_ID or netflix:watch:VIDEO_ID")
	}
	alias, id, _ := strings.Cut(args[0], ":")
	var uri string
	switch {
	case alias == "youtube" && youtubeID.MatchString(id):
		uri = "https://www.youtube.com/watch?v=" + id
	case alias == "netflix" && strings.HasPrefix(id, "watch:") && netflixID.MatchString(strings.TrimPrefix(id, "watch:")):
		uri = "https://www.netflix.com/watch/" + strings.TrimPrefix(id, "watch:")
	case alias == "netflix" && netflixID.MatchString(id):
		uri = "https://www.netflix.com/title/" + id
	default:
		return step{}, errors.New("invalid YouTube video ID or Netflix title ID")
	}
	pkg, _, _ := strings.Cut(apps[alias], "/")
	intent := "-a android.intent.action.VIEW -d '" + uri + "' -p " + pkg
	op := step{cmd: cmd, arg: args[0], intent: intent}
	if cmd == "open" {
		op.request = "am start " + intent
	}
	return op, nil
}

func (c *Client) resolveLink(op step, out Result) error {
	alias, _, _ := strings.Cut(op.arg, ":")
	pkg, _, _ := strings.Cut(apps[alias], "/")
	raw, err := c.run("shell", "cmd package resolve-activity --brief "+op.intent)
	if err != nil {
		return err
	}
	reply := strings.TrimSpace(string(raw))
	component := reply[strings.LastIndexByte(reply, '\n')+1:]
	out["resolved"] = false
	if component == "No activity found" {
		return errors.New("no matching activity for " + alias)
	}
	target, activity, _ := strings.Cut(component, "/")
	if rejected.Match(raw) || target != pkg || activity == "" || strings.ContainsAny(activity, " /\t\r") {
		return errors.New("unexpected activity resolution for " + alias)
	}
	out["resolved"], out["component"] = true, component
	return nil
}
