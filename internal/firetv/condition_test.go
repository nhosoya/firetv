package firetv

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"
)

const uiProbe = "exec-out uiautomator dump /dev/tty"

func TestInvalidConditions(t *testing.T) {
	for _, token := range []string{"assert-app:no", "wait-app:", "wait-text", "assert-focus:  ", "wait-focus-id:", "assert-foo:a", "wait-text:" + strings.Repeat("字", 301)} {
		if _, err := Plan([]string{"home", token}, "none", 0, 0, time.Second); err == nil {
			t.Fatal(token)
		}
	}
}

func TestConditionGate(t *testing.T) {
	const item = `<node package="p" resource-id="p:id/item" focused="true" content-desc="キッズ: A"/>`
	const screen = "<hierarchy>" + item + "</hierarchy>"
	for _, tc := range []struct {
		token, xml string
		match      bool
	}{
		{"assert-focus:キッズ: A", screen, true},
		{"assert-focus-id:item", screen, true},
		{"assert-text:キッズ: A", screen, true},
		{"assert-text:キッズ", screen, false},
		{"assert-focus:キッズ: A", strings.Replace(screen, "focused", "selected", 1), false},
		{"assert-focus-id:item", "<hierarchy>" + item + item + "</hierarchy>", false},
		{"assert-text:キッズ: A", strings.Replace(screen, "<node", `<node password="true"`, 1), false},
		{"assert-text:キッズ: A", strings.Replace(screen, "<node", `<node visible-to-user="false"`, 1), false},
		{"assert-text:キッズ: A", "<hierarchy>" + strings.Repeat(`<node text="x"/>`, 81) + item + "</hierarchy>", true},
		{"assert-focus:" + strings.Repeat("a", 300), strings.Replace(screen, "キッズ: A", strings.Repeat("a", 301), 1), false},
		{"assert-text:キッズ: A", "<hierarchy>" + item + "<node></hierarchy>", false},
	} {
		t.Run(tc.token, func(t *testing.T) {
			p, err := Plan([]string{tc.token, "right"}, "none", 0, 0, time.Second)
			if err != nil {
				t.Fatal(err)
			}
			c := observer(t, "get-state", "device", uiProbe, tc.xml, "shell input keyevent 22", "")
			out := Result{}
			err = p.Execute(c, out)
			steps := out["steps"].([]Result)
			if (err == nil) != tc.match || steps[0]["matched"] != tc.match || steps[0]["attempts"] != 1 || (len(steps) == 2) != tc.match {
				t.Fatal(out, err)
			}
		})
	}
}

func TestWaitThenAssertFresh(t *testing.T) {
	p, err := Plan([]string{"wait-text:A", "assert-focus:A", "select"}, "inspect", 0, 0, time.Second)
	if err != nil {
		t.Fatal(err)
	}
	c := observer(t, "get-state", "device", uiProbe, strings.Replace(testUI, "A", "B", 1), uiProbe, testUI, uiProbe, strings.Replace(testUI, "A", "C", 1))
	out := Result{}
	err = p.Execute(c, out)
	steps := out["steps"].([]Result)
	if err == nil || len(steps) != 2 || steps[0]["attempts"] != 2 || steps[1]["focus"].(Result)["text"] != "C" || out["final"] != nil {
		t.Fatal(out, err)
	}
}

func TestAssertApp(t *testing.T) {
	p, err := Plan([]string{"assert-app:live", "assert-app:youtube", "select"}, "status", 0, 0, time.Second)
	if err != nil {
		t.Fatal(err)
	}
	c := observer(t, "get-state", "device", "shell "+appQuery, testActivity, "shell "+appQuery, testActivity)
	out := Result{}
	err = p.Execute(c, out)
	steps := out["steps"].([]Result)
	if err == nil || len(steps) != 2 || steps[0]["matched"] != true || steps[1]["matched"] != false || steps[1]["package"] != "com.panasonic.dtv.livetv" {
		t.Fatal(err, out)
	}
}

func TestConditionDeadlineAndTransport(t *testing.T) {
	for _, timeout := range []bool{true, false} {
		p, err := Plan([]string{"wait-focus:A", "select"}, "status", 0, 0, 30*time.Millisecond)
		if err != nil {
			t.Fatal(err)
		}
		calls := 0
		c := Client{runContext: func(ctx context.Context, args ...string) ([]byte, error) {
			calls++
			if calls == 1 {
				return []byte("device"), nil
			}
			if timeout {
				<-ctx.Done()
				return []byte(testUI), nil
			}
			return nil, errors.New("offline")
		}}
		out := Result{}
		err = p.Execute(&c, out)
		if err == nil || calls != 2 || strings.Contains(err.Error(), "timeout") != timeout {
			t.Fatal(err, out)
		}
	}
}

func TestConditionObservationReuse(t *testing.T) {
	for _, tc := range []struct{ token, after, request, reply string }{
		{"wait-focus:A", "focus", uiProbe, testUI},
		{"wait-app:live", "app", "shell " + appQuery, testActivity},
	} {
		p, err := Plan([]string{tc.token}, tc.after, 0, 0, time.Second)
		if err != nil {
			t.Fatal(err)
		}
		c := observer(t, "get-state", "device", tc.request, tc.reply)
		out := Result{}
		if err := p.Execute(c, out); err != nil || out["final_step"] != 1 {
			t.Fatal(out, err)
		}
	}
}

func TestContainerFocus(t *testing.T) {
	for _, tc := range []struct{ children, want string }{
		{`<node><node text="Demo"/></node>`, "Demo"},
		{`<node content-desc="Demo"/>`, "Demo"},
		{`<node text="Demo"/><node text="Other"/>`, ""},
		{`<node clickable="true" text="Demo"/>`, ""},
		{`<node password="true"><node text="Demo"/></node>`, ""},
		{`<node visible-to-user="false"><node text="Demo"/></node>`, ""},
	} {
		xml := `<hierarchy><node resource-id="p:id/action" clickable="true" focused="true">` + tc.children + `</node><node text="Sibling"/></hierarchy>`
		ui, err := parseUI([]byte(xml))
		if err != nil {
			t.Fatal(err)
		}
		f := ui["focus"].(Result)
		if f["id"] != "action" || f["text"] != tc.want || (tc.want != "" && f["text_source"] != "descendant") {
			t.Fatal(f)
		}
		c := observer(t, uiProbe, xml)
		op, err := parseCondition("assert-focus", "Demo")
		if err != nil {
			t.Fatal(err)
		}
		if err := c.checkCondition(op, time.Second, Result{}); (err == nil) != (tc.want != "") {
			t.Fatal(tc, err)
		}
	}
}
