package main

import (
	"context"
	"errors"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
)

// Only fixed instructions, a metadata-free JPEG and an output schema reach the CLI.
// Never run the agent in the application checkout or the database directory.
func analyze(ctx context.Context, photo []byte) (result, error) {
	dir, err := os.MkdirTemp("", "peek-scan-")
	if err != nil {
		return result{}, err
	}
	defer os.RemoveAll(dir)
	if err = os.WriteFile(filepath.Join(dir, "vehicle.jpg"), photo, 0600); err != nil {
		return result{}, err
	}
	if err = os.WriteFile(filepath.Join(dir, "schema.json"), []byte(schema), 0600); err != nil {
		return result{}, err
	}
	cmd := exec.CommandContext(ctx, "codex", "exec",
		"--ephemeral", "--skip-git-repo-check", "--sandbox", "read-only",
		"--ignore-user-config", "--web-search", "disabled", "--no-read-memories", "--no-subagents",
		"--disable", "shell_tool", "--disable", "unified_exec", "--disable", "apps", "--disable", "plugins",
		"--image", "vehicle.jpg", "--output-schema", "schema.json", "--output-last-message", "result.json", "-")
	cmd.Dir = dir
	cmd.Stdin = strings.NewReader(prompt)
	for _, name := range []string{"HOME", "USER", "PATH", "LANG", "TMPDIR", "CODEX_HOME", "SSL_CERT_FILE", "SSL_CERT_DIR"} {
		if value, ok := os.LookupEnv(name); ok {
			cmd.Env = append(cmd.Env, name+"="+value)
		}
	}
	if err = cmd.Run(); err != nil {
		return result{}, err
	}
	f, err := os.Open(filepath.Join(dir, "result.json"))
	if err != nil {
		return result{}, err
	}
	defer f.Close()
	data, err := io.ReadAll(io.LimitReader(f, 32769))
	if err != nil {
		return result{}, err
	}
	if len(data) > 32768 {
		return result{}, errors.New("card too large")
	}
	return parseResult(data)
}
