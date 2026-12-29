#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034,SC2059,SC2154,SC2317
# Regression checks for env-guard: what the security review of the build found.
# Not part of the tests-first contract (test-env-guard.sh), whose helpers and
# runner it borrows: all of that file but its parts.
# Usage: bash enforcement/test-env-guard-3.sh [part]
here=$(cd "$(dirname "$0")" && pwd)
eval "$(sed '/^# --- EG1, EG10/,$d' "$here/test-env-guard.sh")"
parts='psparens runners deletelong gitwords base64 messages shapes codenames'
last_part=slow # measures time, so it runs alone
extra_part=

part_psparens() {
  begin psparens; mkdir -p "$P/backend"; key "$P/backend/.env"; TOOL=PowerShell
  table 'M1' <<'E'
no Get-Content (Join-Path $PWD ".env")
no Get-Content (Join-Path $PWD ".env") -Raw
no Get-Content (Join-Path $PSScriptRoot ".env")
no Get-Content (Join-Path $PWD.Path '.env')
no Get-Content (Join-Path (Get-Location) '.env')
no Get-Content -Path (Join-Path "backend" ".env")
no Get-Content (Join-Path -Path backend -ChildPath .env)
no Get-Content (Join-Path (Join-Path $PWD backend) .env)
no Get-Content (Resolve-Path .env)
no Get-Content (Resolve-Path .env).Path
no Get-Content (Get-Item .env).FullName
no Get-Content (Convert-Path .env)
no Get-Content ('.env')
no Get-Content src/a.txt, (Join-Path $PWD .env)
no (Join-Path $PWD .env) | Get-Content
no [System.IO.File]::ReadAllText((Join-Path $PWD '.env'))
no [IO.File]::ReadAllText([IO.Path]::Combine($PWD, '.env'))
no Copy-Item (Join-Path $PWD .env) out.txt
no Copy-Item .env.example (Join-Path $PWD .env)
no Remove-Item (Join-Path $PWD .env)
no Set-Content (Join-Path $PWD .env) 'A=1'
no Set-Content -Path (Join-Path $PWD .env) -Value 'A=1'
no 'A=1' | Out-File (Join-Path $PWD .env)
ok Get-Content (Join-Path $PWD "src/a.txt")
ok Get-Content (Join-Path $PWD ".env.example")
ok Get-Content (Resolve-Path src/a.txt)
ok Copy-Item .env.example (Join-Path $PWD .env.not-there)
ok Remove-Item (Join-Path $PWD src/a.txt)
ok Write-Output (Join-Path $PWD .env)
E
  table 'M2' <<'E'
no foreach ($l in Get-Content .env) { $l }
no foreach ($l in (Get-Content .env)) { $l }
no foreach($l in gc (Join-Path $PWD .env)){ $l }
ok foreach ($l in Get-Content src/a.txt) { $l }
ok foreach ($l in 1..3) { $l }
E
  TOOL=Bash; table 'M1 from Bash' <<'E'
no pwsh -c 'Get-Content (Join-Path $PWD ".env")'
no pwsh -NoProfile -Command 'foreach ($l in Get-Content .env) { $l }'
ok pwsh -c 'Get-Content (Join-Path $PWD "src/a.txt")'
E
  no_leak 'EG10 PowerShell parentheses:'
}

part_runners() {
  begin runners
  table 'm5' <<'E'
no uv run python -c "print(open('.env').read())"
no uv run --with rich python -c "print(open('.env').read())"
no uv run -- python -c "print(open('.env').read())"
no poetry run python -c "print(open('.env').read())"
no pipenv run python -c "print(open('.env').read())"
no npx tsx -e "console.log(require('fs').readFileSync('.env','utf8'))"
no tsx -e "console.log(require('fs').readFileSync('.env','utf8'))"
no ts-node -e "console.log(require('fs').readFileSync('.env','utf8'))"
no npx ts-node -P tsconfig.json -e "console.log(require('fs').readFileSync('.env','utf8'))"
no pnpm vercel env pull .env.local
no yarn vercel env pull .env.local
no npx vercel env pull .env.local
ok uv run pytest
ok uv run --env-file .env python main.py
ok poetry run python -c "print(1)"
ok npx tsx --env-file=.env src/main.ts
ok pnpm vercel env pull .env.not-there
ok pnpm install
ok pnpm run build
E
  table 'm13' <<'E'
no kubectl exec -it pod -n ns -- cat /app/.env
no kubectl exec pod -c web -- cat /app/.env
no kubectl -n ns exec -it pod -- sh -c 'cat /app/.env'
no kubectl exec pod -- cat /app/.env
ok kubectl exec -it pod -n ns -- cat /app/readme.txt
ok kubectl exec -it pod -n ns -- ls -la /app
E
}

part_deletelong() {
  begin deletelong
  table 'm4' <<'E'
no rm --recursive sub
no rm --recursive --force sub
no rm --force --recursive sub
ok rm --recursive src
ok rm --recursive --force build
E
}

part_gitwords() {
  begin gitwords; public_repo; at "$K"
  local c
  for c in 'git diff {HEAD,--output=pwned.txt}' 'git diff {--stat,--output=pwned.txt} -p' 'git log -p {-1,--output=pwned.txt}' 'git show {HEAD,--output=pwned.txt}' \
    'git diff --since --output=pwned.txt' 'git log -p -n --output=pwned.txt' 'git stash show -p {-u,--output=pwned.txt}' 'git diff --output=pwned.txt' \
    'git grep --untracked foo {src,--output=pwned.txt}' 'git clean -xdf {src,--output=pwned.txt}' 'find {.,-fprint} pwned.txt -delete'; do
    sh_call "$c"; t "m9 the hook writes no file: $c" eval '[ ! -e "$K/pwned.txt" ] && [ ! -e "$K/src/pwned.txt" ]'
    rm -f -- "$K/pwned.txt" "$K/src/pwned.txt"
  done
  sh_call 'git diff {HEAD,--output=pwned.txt}'; t 'm9 a flag from a brace is not passed in silence' eval 'noted || blocked'
  sh_call 'git diff {.env.shared,src}'; t 'm9 a brace without a flag is still checked' blocked
}

part_base64() {
  begin base64
  printf 'FIRST=1\nKEY=abc\naGVsbG8_d29ybGQ=\nLATER=1\n' > "$P/.env.url"; eg names .env.url
  t 'm8 names does not print the second line of a base64url key' eval '[ "$rc" = 0 ] && ! grep -q aGVsbG8 <<<"$out$err" && ! grep -q LATER <<<"$out" && grep -q FIRST <<<"$out"'
  printf 'my_var=\nMY_VAR_2=\nmy_var_2=\nLAST=1\n' > "$P/.env.url"; eg names .env.url
  t 'm8 plain names with _ are still shown' eval '[ "$rc" = 0 ] && grep -q "^my_var: empty" <<<"$out" && grep -q MY_VAR_2 <<<"$out" && grep -q my_var_2 <<<"$out" && grep -q LAST <<<"$out"'
}

part_messages() {
  begin messages
  sh_call 'T=$(mktemp -d); printf "A=1\n" > "$T/.env"'; t 'm2 a folder in a variable stays blocked' blocked
  t 'm2 the message says that the folder is not known, and to write it out' eval 'said "folder is not known" && said "write the path out"'
  sh_call 'echo A=1 > .env'; t 'm2 not said for a known folder' eval 'blocked && ! said "folder is not known"'
  # BSD grep reads -Z as "decompress".
  local real; real=$(command -v grep); mkdir -p "$H/bsd"; key "$P/sub/.env"
  printf '#!%s\nfor a in "$@"; do case $a in --) break ;; --*) ;; -*Z*) exit 1 ;; esac; done\nexec %s "$@"\n' "$(command -v bash)" "$real" > "$H/bsd/grep"; chmod +x "$H/bsd/grep"
  js 'grep -rl API_TOKEN . | xargs cat'; printf '{"cwd":%s,"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":%s}}' "$CWDJ" "$J" > "$H/in.json"
  out=$(cd "$CWD" && PATH="$H/bsd:$PATH" bash "$G" hook < "$H/in.json" 2>"$H/err"); rc=$?; kept bsd; t 'm12 the names that grep finds, with the flags of BSD grep' blocked
}

part_shapes() {
  begin shapes
  raw_in() { printf '%s' "$2" > "$H/in.json"; hook "$1"; t "m11 $1" "$3"; }
  raw_in 'tool_input before tool_name: Bash' "{\"cwd\":$CWDJ,\"tool_input\":{\"command\":\"cat .env\"},\"tool_name\":\"Bash\"}" blocked
  raw_in 'tool_input before tool_name: Read' "{\"cwd\":$CWDJ,\"tool_input\":{\"file_path\":\".env\"},\"tool_name\":\"Read\"}" blocked
  raw_in 'a space before the colon: Bash' "{\"cwd\" : $CWDJ,\"tool_name\" : \"Bash\",\"tool_input\" : {\"command\" : \"cat .env\"}}" blocked
  raw_in 'a space before the colon: Read' "{\"cwd\" : $CWDJ,\"tool_name\" : \"Read\",\"tool_input\" : {\"file_path\" : \".env\"}}" blocked
  raw_in 'only the path has the space' "{\"cwd\":$CWDJ,\"tool_name\":\"Read\",\"tool_input\":{\"file_path\" : \".env\"}}" blocked
  raw_in 'line breaks around the colon' "{\"cwd\":$CWDJ,\"tool_name\":\"Read\",\"tool_input\":{\"file_path\":"$'\n'"\".env\"}}" blocked
  raw_in 'Grep with a space before the colon' "{\"cwd\":$CWDJ,\"tool_name\":\"Grep\",\"tool_input\":{\"pattern\":\"x\",\"path\":\".env\",\"output_mode\" : \"content\"}}" blocked
  raw_in 'the same for a plain file passes' "{\"cwd\":$CWDJ,\"tool_input\":{\"file_path\":\"src/a.txt\"},\"tool_name\":\"Read\"}" passed
  raw_in 'a tool that is not covered passes' "{\"cwd\":$CWDJ,\"tool_name\":\"mcp__x__read\",\"tool_input\":{\"path\":\".env\"}}" passed
}

# A name such as 'menu.key' in code is mostly a field or a text. Without a slash it
# counts only when the file is there; .env always counts.
part_codenames() {
  begin codenames; key "$P/server.key"; printf -- '-----BEGIN %s-----\n%s\n' "$PK" "$M" > "$P/tls.pem"
  table 'EG2 names in code' <<'E'
ok node -e "t('menu.key')"
ok node -e 't("menu.key", `a.p12`, "app.jks")'
ok python -c "print(d['menu.key'], 'x.pem')"
ok python3 - <<'PY'@Nprint(t("menu.key"))@NPY
ok perl -e 'print "menu.key"'
ok jq '."menu.key"' src/a.json
ok jq -r '.["menu.key"], .["id_rsa"]' src/a.json
ok awk '{ print "menu.key" }' src/a.txt
no node -e "fs.readFileSync('server.key')"
no node -e "fs.readFileSync('SERVER.KEY'.toLowerCase(), 'server.key')"
no python -c "print(open('tls.pem').read())"
no perl -e 'open F, "<server.key"; print <F>'
no cd keys && node -e "fs.readFileSync('id_rsa')"
no node -e "fs.readFileSync('./other.key')"
no node -e "fs.readFileSync('/srv/nowhere/other.key')"
no node -e 'fs.readFileSync(`${dir}/other.key`)'
no node -e 'fs.readFileSync("certs\\other.key")'
no cd /srv/nowhere && node -e "fs.readFileSync('.env')"
no node -e "fs.readFileSync('.env.staging')"
no node -e "fs.readFileSync('.dev.vars.staging')"
no cd "$X" && node -e "fs.readFileSync('server.key')"
no ssh host.invalid "node -e \"fs.readFileSync('server.key')\""
no cat other.key
no jq . other.key
E
  no_leak 'EG10 names in code:'
}

part_slow() {
  begin slow; local start took order name self n pid; self=$(command -v bash); mkdir -p "$H/hang" "$H/bad"
  printf '#!%s\necho $$ >> "%s/pids"\nexec sleep 40\n' "$self" "$H" > "$H/hang/find"; chmod +x "$H/hang/find"
  printf '#!%s\nexit 1\n' "$self" > "$H/bad/perl"; chmod +x "$H/bad/perl"
  json() { js "$1"; printf '{"cwd":%s,"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":%s}}' "$CWDJ" "$J" > "$H/in.json"; }
  # The caller sees the end of the hook only when nobody holds its stderr any more.
  with_pipe() { : > "$H/err"; start=$(ms); out=$(cd "$CWD" && PATH="$1:$PATH" bash "$G" hook < "$H/in.json" 2>&1); rc=$?; took=$(( $(ms) - start )); kept "$2"; }
  json 'grep -rn foo .'; : > "$H/pids"; with_pipe "$H/hang" 'find hangs'
  t "M3 find hangs: blocked, and stderr closed in time (${took} ms)" eval 'blocked && [ "$took" -lt 14000 ]'
  t 'M3 the message holds no error of the shell' eval '! grep -q "write error" <<<"$out"'
  sleep 1; pid=$(head -n 1 "$H/pids"); t 'M3 the hanging find was started, and none is left' eval '[ -n "$pid" ] && ! kill -0 "$pid"'
  json 'grep -rln KEY .'; : > "$H/pids"; with_pipe "$H/hang" 'names only'
  t "M3 a search that prints only names starts no walk (${took} ms)" eval 'passed && [ ! -s "$H/pids" ]'
  # A Write of 2 MB, with the path first and last.
  for order in first last; do for name in .env src/a.txt; do
    perl -e 'my ($cwd, $f, $o) = @ARGV; my $c = q("content":") . ("a line of \"text\" with \\\\ in it\\n" =~ s/"/\\"/gr) x 60000 . q("); my $p = qq("file_path":"$f");
      print qq({"cwd":$cwd,"hook_event_name":"PreToolUse","tool_name":"Write","tool_input":{), join(",", $o eq "first" ? ($p, $c) : ($c, $p)), "}}"' "$CWDJ" "$name" "$order" > "$H/in.json"
    [ "$(wc -c < "$H/in.json")" -gt 1900000 ] || broken 'fixture: 2 MB'
    start=$(ms); hook 'large Write'; took=$(( $(ms) - start )); sec
    if [ "$name" = .env ]; then t "m10 a Write of 2 MB on .env, path $order, is blocked (${took} ms, aim 2000)" eval 'blocked && [ "$took" -lt 6000 ]'
    else t "m10 a Write of 2 MB on another file, path $order, passes (${took} ms, aim 2000)" eval 'passed && [ "$took" -lt 6000 ]'; fi
    with_pipe "$H/bad" 'large Write, no perl'
    if [ "$name" = .env ]; then t "m10 the same without perl is blocked (${took} ms)" eval 'blocked && [ "$took" -lt 9000 ]'
    else t "m10 the same without perl passes with a note (${took} ms)" eval 'noted && [ "$took" -lt 9000 ]'; fi
  done; done
  no_leak 'EG10 slow calls:'
}

eval "$(sed -n '/^one() {/,$p' "$here/test-env-guard.sh")"
