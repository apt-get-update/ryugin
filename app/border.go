//go:build !silica

// On Umbriel, Ryūgin's window border takes the song's colour: a window rule for its app id in
// ~/.config/umbriel/ryugin.toml, which the user's config includes ([include.optional]), then a
// config reload. No colour (Follow album colours off): the file goes, the user's border is back.
// Other compositors: nothing (niri would need its whole config rewritten).
package main

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strings"
)

var hexColour = regexp.MustCompile(`^#[0-9a-fA-F]{6}$`)

func init() {
	if strings.Contains(strings.ToLower(os.Getenv("XDG_CURRENT_DESKTOP")), "umbriel") {
		setBorder = umbrielBorder
	}
}

func umbrielBorderFile() string {
	dir := os.Getenv("XDG_CONFIG_HOME")
	if dir == "" {
		dir = filepath.Join(os.Getenv("HOME"), ".config")
	}
	return filepath.Join(dir, "umbriel", appID+".toml")
}

// The rule's text: "" when either colour is not a plain #rrggbb.
func umbrielRule(focused, unfocused string) string {
	if !hexColour.MatchString(focused) || !hexColour.MatchString(unfocused) {
		return ""
	}
	return fmt.Sprintf("# Written by Ryūgin: its window border in the playing song's colour.\n"+
		"[[window_rule]]\nmatch.app_id = \"^%s$\"\nborder_color_focused = \"%sFF\"\nborder_color_unfocused = \"%sFF\"\n",
		appID, focused, unfocused)
}

func umbrielBorder(focused, unfocused string) {
	path := umbrielBorderFile()
	rule := umbrielRule(focused, unfocused)
	if old, _ := os.ReadFile(path); string(old) == rule {
		return
	}
	if rule == "" {
		if os.Remove(path) != nil {
			return
		}
	} else if os.MkdirAll(filepath.Dir(path), 0o755) != nil || os.WriteFile(path, []byte(rule), 0o644) != nil {
		return
	}
	_ = exec.Command("umbriel", "msg", "config-reload").Run()
}
