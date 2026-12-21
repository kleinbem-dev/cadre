#!/usr/bin/env bash
# End-to-end tests for the `cadre` CLI wrapper, `cadre.sh`, and `server.py`
# against ephemeral local mock HTTP backends, real `goose-cli`, and stub binaries.
set -euo pipefail

CADRE_BIN="${1:?usage: tests/cli.sh <path-to-cadre-bin> [path-to-cadre-sh] [path-to-server-py]}"
CADRE_SCRIPT="${2:-}"
SERVER_PY="${3:-}"

work=$(mktemp -d)
ephem_pid_file="$work/ephem-mesh.pid"
pids=()
cleanup() {
  if [ -f "$ephem_pid_file" ]; then
    ephem_cleanup_pid=$(cat "$ephem_pid_file" 2>/dev/null || true)
    if [ -n "$ephem_cleanup_pid" ] && kill -0 "$ephem_cleanup_pid" 2>/dev/null; then
      kill "$ephem_cleanup_pid" 2>/dev/null || true
      for _ in $(seq 1 10); do
        kill -0 "$ephem_cleanup_pid" 2>/dev/null || break
        sleep 0.05
      done
      kill -9 "$ephem_cleanup_pid" 2>/dev/null || true
    fi
  fi
  for pid in "${pids[@]:-}"; do
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
      kill "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
    fi
  done
  rm -rf "$work"
}
trap cleanup EXIT
trap 'echo "ERR at line $LINENO: $BASH_COMMAND" >&2' ERR

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

free_port() {
  python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()'
}

export HOME="$work/home"
export XDG_CONFIG_HOME="$work/config"
export XDG_STATE_HOME="$work/state"
unset CADRE_AGENTS_FILE
export CADRE_NO_OPEN=1
stubs="$work/stubs"
bash_bin=$(command -v bash)
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_STATE_HOME" "$stubs"

cat >"$stubs/goose" <<EOF
#!$bash_bin
printf 'CMD=goose ARGS=%s PROVIDER=%s MODEL=%s TELEMETRY=%s OLLAMA_HOST=%s CONTEXT=%s\n' \
  "\$*" "\${GOOSE_PROVIDER:-}" "\${GOOSE_MODEL:-}" "\${GOOSE_TELEMETRY_OFF:-}" "\${OLLAMA_HOST:-}" "\${GOOSE_CONTEXT_LIMIT:-}" >"\$STUB_OUT"
EOF

cat >"$stubs/berd" <<EOF
#!$bash_bin
printf 'CMD=berd ARGS=%s PROVIDER=%s MODEL=%s TELEMETRY=%s\n' \
  "\$*" "\${GOOSE_PROVIDER:-}" "\${GOOSE_MODEL:-}" "\${GOOSE_TELEMETRY_OFF:-}" >"\$STUB_OUT"
EOF

cat >"$stubs/buzz-app" <<EOF
#!$bash_bin
printf 'CMD=buzz-app ARGS=%s TELEMETRY=%s\n' "\$*" "\${GOOSE_TELEMETRY_OFF:-}" >"\$STUB_OUT"
EOF

cat >"$stubs/review" <<EOF
#!$bash_bin
printf 'CMD=review ARGS=%s PROVIDER=%s MODEL=%s TELEMETRY=%s OPENAI_HOST=%s OPENAI_BASE_PATH=%s\n' \
  "\$*" "\${GOOSE_PROVIDER:-}" "\${GOOSE_MODEL:-}" "\${GOOSE_TELEMETRY_OFF:-}" "\${OPENAI_HOST:-}" "\${OPENAI_BASE_PATH:-}" >"\$STUB_OUT"
EOF

cat >"$stubs/ai-rules" <<EOF
#!$bash_bin
printf 'CMD=ai-rules ARGS=%s\n' "\$*" >"\$STUB_OUT"
EOF

chmod +x "$stubs/goose" "$stubs/berd" "$stubs/buzz-app" "$stubs/review" "$stubs/ai-rules"

# 1. Version, help output, and malformed arguments on built wrapper binary.
ver_out=$("$CADRE_BIN" --version)
[ "$ver_out" = "cadre 0.1.0" ] || fail "unexpected --version output: $ver_out"
[ "$("$CADRE_BIN" -V)" = "cadre 0.1.0" ] || fail "unexpected -V output"

help_out=$("$CADRE_BIN" --help)
grep -q "cadre ◈" <<<"$help_out" || fail "--help missing banner"
grep -q -- "--backend" <<<"$help_out" || fail "--help missing --backend"
grep -q -- "--agent" <<<"$help_out" || fail "--help missing --agent"
grep -q -- "doctor" <<<"$help_out" || fail "--help missing doctor"
grep -q -- "review" <<<"$help_out" || fail "--help missing review"

for bad in "--backend" "--model" "--agent" "--port" "--port 0" "--port 70000" "--port abc" "--join-file" "--app" "--app invalid" "--unknown-flag" "bogus-cmd"; do
  rc=0
  # shellcheck disable=SC2086
  "$CADRE_BIN" $bad >/dev/null 2>&1 || rc=$?
  [ "$rc" -eq 2 ] || fail "expected exit 2 for '$bad', got $rc"
done

rc=0
"$CADRE_BIN" --backend bogus >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 2 ] || fail "expected exit 2 for '--backend bogus', got $rc"

rc=0
"$CADRE_BIN" --join-file "$work/does-not-exist" >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 1 ] || fail "expected exit 1 for missing --join-file, got $rc"

# 2. Missing optional desktop/builder clients fail cleanly with exit 1.
empty_bin="$work/empty-bin"
mkdir -p "$empty_bin"
for missing_cmd in chat gui review rules; do
  rc=0
  PATH="$empty_bin" "$CADRE_BIN" "$missing_cmd" >/dev/null 2>&1 || rc=$?
  [ "$rc" -eq 1 ] || fail "expected exit 1 when '$missing_cmd' client is missing, got $rc"
done

# 3. `chat` and `rules` dispatch with pass-through args.
export STUB_OUT="$work/out.txt"
PATH="$stubs:$PATH" "$CADRE_BIN" chat -- --relay wss://relay.example.test
grep -q "CMD=buzz-app ARGS=--relay wss://relay.example.test TELEMETRY=1" "$STUB_OUT" ||
  fail "unexpected chat stub output: $(cat "$STUB_OUT")"

: >"$STUB_OUT"
PATH="$stubs:$PATH" "$CADRE_BIN" rules -- generate --agents goose
grep -q "CMD=ai-rules ARGS=generate --agents goose" "$STUB_OUT" ||
  fail "unexpected rules stub output: $(cat "$STUB_OUT")"

# 4. Declarative teammates (`cadre agents` & `--agent`) + Goose MCP config fixture (with secret env).
mkdir -p "$XDG_CONFIG_HOME/cadre" "$XDG_CONFIG_HOME/goose"
cat >"$XDG_CONFIG_HOME/cadre/agents.json" <<'JSON'
[
  {
    "id": "reviewer",
    "handle": "@reviewer",
    "name": "Cadre Reviewer",
    "role": "Diff & Security Auditor",
    "description": "Audits git ranges locally.",
    "avatar": "🔍",
    "harness": "pi-acp",
    "backend": "ollama",
    "model": "qwen2.5-coder:7b",
    "systemPrompt": "Focus on security invariants.",
    "tools": ["git", "review"]
  },
  {
    "id": "ollama-auto",
    "handle": "@ollama-auto",
    "name": "Ollama Auto",
    "backend": "ollama",
    "model": ""
  }
]
JSON

cat >"$XDG_CONFIG_HOME/goose/config.yaml" <<'YAML'
GOOSE_PROVIDER: cadre
extensions:
  memory:
    name: Memory Vault # primary MCP store
    type: stdio # local child process
    enabled: true # active
    envs:
      SUPER_SECRET_TOKEN: top-secret-do-not-leak-999
  disabled_ext:
    name: "Legacy Tool #1" # quoted hash preserved, trailing comment stripped
    type: sse
    enabled: false # temporarily disabled
YAML

agents_out=$("$CADRE_BIN" agents)
grep -q "@reviewer" <<<"$agents_out" || fail "cadre agents missing @reviewer: $agents_out"
grep -q "pi-acp" <<<"$agents_out" || fail "cadre agents missing harness: $agents_out"

rc=0
"$CADRE_BIN" --agent nonexistent >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 1 ] || fail "expected exit 1 for unknown --agent, got $rc"

# 5. Mock MeshLLM & Ollama HTTP servers (including OpenAI /v1/chat/completions).
mesh_port=$(free_port)
python3 - "$mesh_port" <<'PY' &
import http.server, json, sys
port = int(sys.argv[1])
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        if self.path == "/v1/models":
            body = json.dumps({"data": [{"id": "Qwen3-Test-4B", "metadata": {"context_length": 40960}}]}).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        else:
            self.send_response(404)
            self.end_headers()
    def do_POST(self):
        if self.path == "/v1/chat/completions":
            length = int(self.headers.get("Content-Length") or "0")
            req = json.loads(self.rfile.read(length).decode())
            user_text = req["messages"][-1]["content"]
            if req.get("stream"):
                body = (
                    "data: "
                    + json.dumps({
                        "id": "chatcmpl-1",
                        "object": "chat.completion.chunk",
                        "model": req["model"],
                        "choices": [{
                            "index": 0,
                            "delta": {"role": "assistant", "content": f"ack:{user_text}"},
                            "finish_reason": "stop",
                        }],
                    })
                    + "\n\ndata: [DONE]\n\n"
                ).encode()
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
            else:
                body = json.dumps({
                    "model": req["model"],
                    "choices": [{"message": {"role": "assistant", "content": f"ack:{user_text}"}}],
                }).encode()
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
        else:
            self.send_response(404)
            self.end_headers()
http.server.HTTPServer(("127.0.0.1", port), H).serve_forever()
PY
pids+=("$!")

ollama_port=$(free_port)
python3 - "$ollama_port" <<'PY' &
import http.server, json, sys
port = int(sys.argv[1])
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        if self.path == "/api/tags":
            body = json.dumps({"models": [{"name": "qwen2.5-coder:7b"}]}).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        elif self.path == "/api/ps":
            body = json.dumps({"models": [{"name": "qwen2.5-coder:7b", "size_vram": 5368709120}]}).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        else:
            self.send_response(404)
            self.end_headers()
http.server.HTTPServer(("127.0.0.1", port), H).serve_forever()
PY
pids+=("$!")

for _ in $(seq 1 30); do
  curl -fsS "http://127.0.0.1:$mesh_port/v1/models" >/dev/null 2>&1 &&
    curl -fsS "http://127.0.0.1:$ollama_port/api/tags" >/dev/null 2>&1 && break
  sleep 0.1
done

# `cadre doctor` inspects inference, harnesses, toolkit, and MCP extensions without leaking secrets.
doctor_out=$(PATH="$stubs:$PATH" "$CADRE_BIN" doctor --port "$mesh_port")
grep -q "mesh-llm   \[ready\]" <<<"$doctor_out" || fail "doctor missed ready mesh-llm: $doctor_out"
grep -Eq "goose +\[ready\]" <<<"$doctor_out" || fail "doctor missed goose harness: $doctor_out"
grep -q "review     \[ready\]" <<<"$doctor_out" || fail "doctor missed review tool: $doctor_out"
grep -q "memory         \[ready\]" <<<"$doctor_out" || fail "doctor missed MCP memory extension: $doctor_out"
grep -q "disabled_ext   \[disabled\]" <<<"$doctor_out" || fail "doctor missed disabled MCP extension: $doctor_out"
if grep -q "top-secret-do-not-leak-999" <<<"$doctor_out"; then
  fail "doctor leaked secret from config.yaml!"
fi

# `cadre review` wires local provider + model and prepends `review` subcommand for flags.
: >"$STUB_OUT"
PATH="$stubs:$PATH" "$CADRE_BIN" review --backend mesh --port "$mesh_port" -- -base main >/dev/null
grep -q "CMD=review ARGS=review -base main PROVIDER=openai MODEL=Qwen3-Test-4B TELEMETRY=1 OPENAI_HOST=http://127.0.0.1:$mesh_port OPENAI_BASE_PATH=v1/chat/completions" "$STUB_OUT" ||
  fail "unexpected mesh review stub output: $(cat "$STUB_OUT")"

: >"$STUB_OUT"
PATH="$stubs:$PATH" "$CADRE_BIN" review --backend ollama --port "$ollama_port" -- -base main >/dev/null
grep -q "CMD=review ARGS=review -base main PROVIDER=ollama MODEL=qwen2.5-coder:7b TELEMETRY=1" "$STUB_OUT" ||
  fail "unexpected ollama review stub output: $(cat "$STUB_OUT")"

# Exercise real `goose` provider loading inside an isolated GOOSE_PATH_ROOT (mirrors block-review).
real_review_bin="$work/real-review-bin"
mkdir -p "$real_review_bin" "$work/isolated-goose-root"
cat >"$real_review_bin/review" <<EOF
#!$bash_bin
export GOOSE_PATH_ROOT="$work/isolated-goose-root"
export GOOSE_DISABLE_KEYRING=1
exec goose run --no-profile --no-session --text "isolated-review-pass" >"\$STUB_OUT" 2>&1
EOF
chmod +x "$real_review_bin/review"
: >"$STUB_OUT"
if ! PATH="$real_review_bin:$PATH" "$CADRE_BIN" review --backend mesh --port "$mesh_port" >/dev/null; then
  fail "isolated GOOSE_PATH_ROOT mesh review exited non-zero: $(cat "$STUB_OUT")"
fi
grep -q "ack:isolated-review-pass" "$STUB_OUT" ||
  fail "isolated GOOSE_PATH_ROOT mesh review pass failed: $(cat "$STUB_OUT")"

# Built wrapper end-to-end with real `goose-cli` (`-- --help` exits 0 after provider discovery)
"$CADRE_BIN" --backend auto --port "$mesh_port" -- --help >/dev/null

# `serve` against already-running backends exits 0 cleanly (both command-first and option-first).
serve_mesh=$("$CADRE_BIN" serve --backend mesh --port "$mesh_port")
grep -q "already running" <<<"$serve_mesh" || fail "expected mesh already running: $serve_mesh"

serve_ollama=$("$CADRE_BIN" --backend ollama serve --port "$ollama_port")
grep -q "already running" <<<"$serve_ollama" || fail "expected ollama already running: $serve_ollama"

# `gui` against Ollama invokes berd on PATH and writes atomic 32k custom provider JSON on 127.0.0.1.
: >"$STUB_OUT"
PATH="$stubs:$PATH" "$CADRE_BIN" gui --backend ollama --port "$ollama_port" >/dev/null
grep -q "CMD=berd" "$STUB_OUT" || fail "ollama gui failed: $(cat "$STUB_OUT")"
grep -q "MODEL=qwen2.5-coder:7b" "$STUB_OUT" || fail "ollama gui model mismatch: $(cat "$STUB_OUT")"
ollama_prov="$XDG_CONFIG_HOME/goose/custom_providers/cadre-ollama.json"
[ "$(jq -r '.models[0].context_limit' "$ollama_prov")" = "32768" ] || fail "expected 32768 context_limit"
[ "$(jq -r '.base_url' "$ollama_prov")" = "http://127.0.0.1:$ollama_port/v1" ] || fail "expected 127.0.0.1 base_url"

# 6. Direct script assertions with stub `goose`, `--agent @reviewer`, and ephemeral daemon cleanup.
if [ -n "$CADRE_SCRIPT" ]; then
  : >"$STUB_OUT"
  PATH="$stubs:$PATH" "$bash_bin" "$CADRE_SCRIPT" --backend auto --port "$mesh_port" -- --resume >/dev/null
  grep -q "MODEL=Qwen3-Test-4B" "$STUB_OUT" || fail "mesh auto model discovery failed: $(cat "$STUB_OUT")"
  # The context limit MeshLLM reports for the model reaches goose and the provider file.
  grep -q "CONTEXT=40960" "$STUB_OUT" || fail "served context limit not exported: $(cat "$STUB_OUT")"
  [ "$(jq -r '.models[0].context_limit' "$XDG_CONFIG_HOME/goose/custom_providers/mesh.json")" = "40960" ] ||
    fail "expected the served 40960 context_limit in mesh.json"
  : >"$STUB_OUT"
  GOOSE_CONTEXT_LIMIT=8192 PATH="$stubs:$PATH" "$bash_bin" "$CADRE_SCRIPT" --backend mesh --port "$mesh_port" >/dev/null
  grep -q "CONTEXT=8192" "$STUB_OUT" || fail "a GOOSE_CONTEXT_LIMIT of the user's own was overridden: $(cat "$STUB_OUT")"
  grep -q "TELEMETRY=1" "$STUB_OUT" || fail "telemetry off not exported: $(cat "$STUB_OUT")"

  # `--agent @reviewer` selects ollama backend, model, and `--system` prompt from agents.json
  : >"$STUB_OUT"
  agent_err=$({ PATH="$stubs:$PATH" "$bash_bin" "$CADRE_SCRIPT" --agent @reviewer --port "$ollama_port" >/dev/null; } 2>&1)
  grep -q "declared with harness pi-acp; this session runs goose" <<<"$agent_err" ||
    fail "--agent @reviewer did not note its pi-acp harness: $agent_err"
  grep -q "PROVIDER=ollama MODEL=qwen2.5-coder:7b" "$STUB_OUT" ||
    fail "--agent @reviewer did not select ollama/model: $(cat "$STUB_OUT")"
  grep -q -- "--system Focus on security invariants." "$STUB_OUT" ||
    fail "--agent @reviewer did not pass --system prompt: $(cat "$STUB_OUT")"

  warn_err=$({ PATH="$stubs:$PATH" "$bash_bin" "$CADRE_SCRIPT" --backend mesh --port "$mesh_port" --model NonExistentModel >/dev/null; } 2>&1)
  grep -q "Warning: model 'NonExistentModel' is not served" <<<"$warn_err" ||
    fail "expected unserved model warning, got: $warn_err"
  grep -q "MODEL=Qwen3-Test-4B" "$STUB_OUT" || fail "fallback model not selected: $(cat "$STUB_OUT")"

  : >"$STUB_OUT"
  PATH="$stubs:$PATH" "$bash_bin" "$CADRE_SCRIPT" --backend auto --port "$ollama_port" >/dev/null
  grep -q "PROVIDER=ollama MODEL=qwen2.5-coder:7b TELEMETRY=1 OLLAMA_HOST=http://127.0.0.1:$ollama_port" "$STUB_OUT" ||
    fail "ollama auto session failed: $(cat "$STUB_OUT")"

  # Ephemeral MeshLLM spawn & cleanup: starts daemon on free port and kills it on exit.
  ephem_port=$(free_port)
  cat >"$stubs/mesh-llm" <<EOF
#!$bash_bin
printf '%s\n' "\$*" >"$work/mesh-args.txt"
exec python3 - "$ephem_port" "$ephem_pid_file" <<'PY'
import http.server, json, os, sys
port = int(sys.argv[1])
with open(sys.argv[2], "w") as f:
    f.write(str(os.getpid()))
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        if self.path == "/v1/models":
            body = json.dumps({"data": [{"id": "Ephemeral-Model"}]}).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(body)
        else:
            self.send_response(404)
            self.end_headers()
http.server.HTTPServer(("127.0.0.1", port), H).serve_forever()
PY
EOF
  chmod +x "$stubs/mesh-llm"

  join_tok="$work/join.tok"
  echo "invite-secret" >"$join_tok"
  : >"$STUB_OUT"
  PATH="$stubs:$PATH" "$bash_bin" "$CADRE_SCRIPT" --backend mesh --port "$ephem_port" --join-file "$join_tok" >/dev/null
  grep -q "MODEL=Ephemeral-Model" "$STUB_OUT" || fail "ephemeral mesh model not used: $(cat "$STUB_OUT")"
  grep -q -- "--join-file $join_tok" "$work/mesh-args.txt" || fail "--join-file not forwarded: $(cat "$work/mesh-args.txt")"
  if grep -Eq -- '--(auto|publish)' "$work/mesh-args.txt"; then
    fail "mesh-llm invoked with forbidden public flag: $(cat "$work/mesh-args.txt")"
  fi
  ephem_pid=$(cat "$ephem_pid_file")
  for _ in $(seq 1 20); do
    kill -0 "$ephem_pid" 2>/dev/null || break
    sleep 0.1
  done
  if kill -0 "$ephem_pid" 2>/dev/null; then
    fail "ephemeral mesh-llm pid $ephem_pid leaked after cadre exit"
  fi
fi

# 7. `cadre web` / `server.py` serves SPA fallback, security headers, live /api/status (agents + MCP), and /api/chat.
web_port=$(free_port)
CADRE_WEB_PORT="$web_port" "$CADRE_BIN" web --backend mesh --port "$mesh_port" >"$work/web.log" 2>&1 &
web_pid=$!
pids+=("$web_pid")

web_ready=0
for _ in $(seq 1 40); do
  if curl -fsS "http://127.0.0.1:$web_port/health" 2>/dev/null | grep -q '"ok"'; then
    web_ready=1
    break
  fi
  sleep 0.1
done
[ "$web_ready" -eq 1 ] || {
  cat "$work/web.log" >&2
  fail "cadre web failed health check on port $web_port"
}

headers=$(curl -fsSI "http://127.0.0.1:$web_port/")
grep -qi "content-security-policy:" <<<"$headers" || fail "missing CSP header"
grep -qi "x-content-type-options: nosniff" <<<"$headers" || fail "missing nosniff header"

curl -fsS "http://127.0.0.1:$web_port/deep/spa/route" | grep -qi '<!doctype html>' ||
  fail "SPA fallback failed on /deep/spa/route"

missing_code=$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$web_port/missing-asset.js")
[ "$missing_code" = "404" ] || fail "expected 404 on /missing-asset.js, got $missing_code"

status_json=$(curl -fsS "http://127.0.0.1:$web_port/api/status")
[ "$(jq -r '.activeBackend' <<<"$status_json")" = "mesh" ] || fail "unexpected activeBackend: $status_json"
[ "$(jq -r '.defaultModel' <<<"$status_json")" = "Qwen3-Test-4B" ] || fail "unexpected defaultModel: $status_json"
[ "$(jq -r '.chatEnabled' <<<"$status_json")" = "true" ] || fail "expected chatEnabled=true on loopback"
[ "$(jq -r '.agents[0].handle' <<<"$status_json")" = "@reviewer" ] || fail "expected @reviewer in /api/status: $status_json"
[ "$(jq -r '.agents[1].model' <<<"$status_json")" = "qwen2.5-coder" ] || fail "ollama agent with omitted model inherited mesh model: $status_json"
[ "$(jq -r '.extensions[0].name' <<<"$status_json")" = "Memory Vault" ] || fail "expected Memory Vault extension: $status_json"
[ "$(jq -r '.extensions[0].enabled' <<<"$status_json")" = "true" ] || fail "expected Memory Vault enabled=true: $status_json"
[ "$(jq -r '.extensions[1].name' <<<"$status_json")" = "Legacy Tool #1" ] || fail "expected quoted # preserved in Legacy Tool #1: $status_json"
[ "$(jq -r '.extensions[1].enabled' <<<"$status_json")" = "false" ] || fail "expected disabled_ext enabled=false despite inline comment: $status_json"
if grep -q "top-secret-do-not-leak-999" <<<"$status_json"; then
  fail "/api/status leaked secret from config.yaml: $status_json"
fi

chat_resp=$(curl -fsS -X POST "http://127.0.0.1:$web_port/api/chat" \
  -H 'Content-Type: application/json' \
  -H "Origin: http://127.0.0.1:$web_port" \
  -d '{"messages":[{"role":"user","content":"hello cadre"}]}')
[ "$(jq -r '.reply' <<<"$chat_resp")" = "ack:hello cadre" ] || fail "unexpected /api/chat reply: $chat_resp"

plain_code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "http://127.0.0.1:$web_port/api/chat" \
  -H 'Content-Type: text/plain' \
  -d '{"messages":[{"role":"user","content":"csrf"}]}')
[ "$plain_code" = "415" ] || fail "expected 415 for text/plain /api/chat, got $plain_code"

xorigin_code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "http://127.0.0.1:$web_port/api/chat" \
  -H 'Content-Type: application/json' \
  -H 'Origin: https://evil.example' \
  -d '{"messages":[{"role":"user","content":"csrf"}]}')
[ "$xorigin_code" = "403" ] || fail "expected 403 for cross-origin /api/chat, got $xorigin_code"

kill -TERM "$web_pid" 2>/dev/null || true
wait "$web_pid" 2>/dev/null || true

# 8. `server.py` security invariants: SSRF upstream guard and non-loopback /api/chat gate.
if [ -n "$SERVER_PY" ]; then
  static_stub="$work/static"
  mkdir -p "$static_stub"
  echo '<!doctype html><title>stub</title>' >"$static_stub/index.html"

  rc=0
  python3 "$SERVER_PY" --static-dir "$static_stub" --mesh-url "http://10.0.0.1:9337" >/dev/null 2>&1 || rc=$?
  [ "$rc" -eq 2 ] || fail "expected SSRF guard exit 2 for non-loopback --mesh-url, got $rc"

  pub_port=$(free_port)
  python3 "$SERVER_PY" \
    --host 0.0.0.0 \
    --port "$pub_port" \
    --static-dir "$static_stub" \
    --backend ollama \
    --ollama-url "http://127.0.0.1:$ollama_port" &
  pub_pid=$!
  pids+=("$pub_pid")

  for _ in $(seq 1 30); do
    curl -fsS "http://127.0.0.1:$pub_port/health" >/dev/null 2>&1 && break
    sleep 0.1
  done

  pub_status=$(curl -fsS "http://127.0.0.1:$pub_port/api/status")
  [ "$(jq -r '.activeBackend' <<<"$pub_status")" = "ollama" ] || fail "expected ollama activeBackend: $pub_status"
  [ "$(jq -r '.agents[1].model' <<<"$pub_status")" = "qwen2.5-coder:7b" ] || fail "expected ollama-auto to resolve live ollama model: $pub_status"
  [ "$(jq -r '.nodes[0].vramUsedGb' <<<"$pub_status")" = "5" ] || [ "$(jq -r '.nodes[0].vramUsedGb' <<<"$pub_status")" = "5.0" ] ||
    fail "expected 5GB VRAM from /api/ps: $pub_status"
  [ "$(jq -r '.chatEnabled' <<<"$pub_status")" = "false" ] || fail "expected chatEnabled=false on 0.0.0.0 without flag"

  pub_chat_code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "http://127.0.0.1:$pub_port/api/chat" \
    -H 'Content-Type: application/json' \
    -d '{"messages":[{"role":"user","content":"blocked"}]}')
  [ "$pub_chat_code" = "403" ] || fail "expected 403 on 0.0.0.0 /api/chat without --enable-chat-proxy, got $pub_chat_code"

  kill -TERM "$pub_pid" 2>/dev/null || true
  wait "$pub_pid" 2>/dev/null || true

  auto_port=$(free_port)
  unused_ollama_port=$(free_port)
  python3 "$SERVER_PY" \
    --host 127.0.0.1 \
    --port "$auto_port" \
    --static-dir "$static_stub" \
    --backend auto \
    --default-model "Qwen3-Custom-Mesh" \
    --mesh-url "http://127.0.0.1:$mesh_port" \
    --ollama-url "http://127.0.0.1:$unused_ollama_port" &
  auto_pid=$!
  pids+=("$auto_pid")

  for _ in $(seq 1 30); do
    curl -fsS "http://127.0.0.1:$auto_port/health" >/dev/null 2>&1 && break
    sleep 0.1
  done

  auto_status=$(curl -fsS "http://127.0.0.1:$auto_port/api/status")
  [ "$(jq -r '.agents[1].model' <<<"$auto_status")" = "qwen2.5-coder" ] ||
    fail "auto mode with --model leaked mesh model to ollama agent: $auto_status"

  kill -TERM "$auto_pid" 2>/dev/null || true
  wait "$auto_pid" 2>/dev/null || true
fi

echo "cli: ok"
