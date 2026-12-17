#!/usr/bin/env bash
# Fail-closed PreToolUse guard for Antigravity CLI (.agents/hooks.json).
# Mirrors global deny rules portably inside any workspace.
set -u

fail_closed() {
  local reason="${1:-unknown error}"
  printf '{"decision":"deny","reason":"pre-tool-guard failed closed: %s"}\n' "$reason"
  exit 0
}

if ! command -v python3 >/dev/null 2>&1; then
  fail_closed "python3 not found"
fi

IFS= read -r -d '' PY_SCRIPT <<'PY' || true
import fnmatch
import json
import os
import posixpath
import re
import sys


def deny(reason: str) -> None:
    print(json.dumps({"decision": "deny", "reason": reason}))
    sys.exit(0)


def allow_passthrough() -> None:
    print('{"decision": "allow"}')
    sys.exit(0)


ALLOWED_ENV_EXACT = {
    ".env.example",
    ".env.sample",
    ".env.template",
    ".env.dist",
    ".env.schema",
}

ALLOWED_ENV_SUFFIXES = (
    ".example",
    ".sample",
    ".template",
)

DENIED_SECRET_FILENAMES_LOWER = {
    "id_rsa",
    "id_ed25519",
    ".pypirc",
    ".netrc",
    "credentials.json",
}

DENIED_LOCKFILES_LOWER = {
    "pnpm-lock.yaml",
    "package-lock.json",
    "yarn.lock",
    "bun.lock",
    "bun.lockb",
    "cargo.lock",
    "uv.lock",
    "poetry.lock",
    "pipfile.lock",
    "package.resolved",
    "podfile.lock",
    "go.sum",
}

DENIED_EXTENSIONS = (
    ".pem",
    ".key",
    ".p8",
    ".p12",
    ".pfx",
    ".keystore",
    ".jks",
    ".mobileprovision",
    ".provisionprofile",
)

# Sensitive credential directories blocked anywhere in an absolute or relative path
DENIED_SENSITIVE_DIR_SEGMENTS_LOWER = {
    ".ssh",
    ".aws",
    ".gnupg",
}

# Build/vendor directories blocked anywhere inside the workspace (relative to cwd)
DENIED_BUILD_DIR_SEGMENTS_LOWER = {
    "node_modules",
    "deriveddata",
    ".build",
    ".next",
    ".venv",
    ".godot",
    ".codegraph",
}

# Generic names that are also common source packages; block at output roots, not under source dirs
DENIED_ROOT_BUILD_DIRS_LOWER = {
    "dist",
    "target",
}

SOURCE_PARENT_DIRS_LOWER = {
    "src",
    "internal",
    "pkg",
    "cmd",
    "lib",
    "app",
    "components",
    "features",
    "modules",
    "test",
    "tests",
}

DENIED_SUBPATHS_LOWER = (
    "library/artifacts",
    "library/bee",
    "library/packagecache",
    "library/scriptassemblies",
    "library/shadercache",
)

ALLOWED_SIGNING_TOOLS = {
    "codesign",
    "xcrun",
    "security",
    "xcodebuild",
    "productsign",
    "pkgbuild",
    "sign_update",
    "keytool",
    "jarsigner",
    "apksigner",
    "cosign",
    "minisign",
    "rcodesign",
}

ALLOWED_OPENSSL_SIGNING_SUBCMDS = {
    "dgst",
    "cms",
    "smime",
}

SHELL_WRAPPER_BINS = {
    "env",
    "command",
    "sudo",
    "nohup",
    "time",
}

GIT_FLAGS_WITH_VALUE = {
    "-C",
    "-c",
    "--git-dir",
    "--work-tree",
    "--namespace",
    "--super-prefix",
    "--config-env",
}

FILE_PATH_TOOLS = {
    # Active Antigravity CLI file & directory/search tools
    "read_file",
    "write_file",
    "edit_file",
    "list_dir",
    "find_by_name",
    "grep_search",
    # Legacy fallbacks for older tests/clients
    "view_file",
    "write_to_file",
    "replace_file_content",
    "multi_replace_file_content",
}


def normalize_path(raw: str) -> str:
    expanded = os.path.expanduser(raw.strip())
    replaced = expanded.replace("\\", "/")
    return posixpath.normpath(replaced)


def is_secret_env(base_lower: str) -> bool:
    if base_lower in ALLOWED_ENV_EXACT:
        return False
    if base_lower.startswith(".env.") and base_lower.endswith(ALLOWED_ENV_SUFFIXES):
        return False
    if base_lower in (".env", ".envrc") or base_lower.startswith(".env.") or base_lower.startswith(".env*"):
        return True
    # Catch shell glob patterns explicitly targeting .env (e.g., .en?, .en[v], .e*nv)
    if base_lower.startswith(".e") and any(ch in base_lower for ch in "*?["):
        if fnmatch.fnmatch(".env", base_lower) or fnmatch.fnmatch(".env.local", base_lower):
            return True
    return False


def is_secret_filename(base_lower: str) -> bool:
    if base_lower in DENIED_SECRET_FILENAMES_LOWER:
        return True
    if base_lower.endswith(".json") and (
        base_lower.startswith("service-account") or "serviceaccount" in base_lower
    ):
        return True
    return False


def workspace_relative_parts(norm: str, cwd: str) -> list:
    if not cwd:
        return [p for p in norm.split("/") if p and p != "."]
    cwd_candidates = [normalize_path(cwd)]
    try:
        real_cwd = normalize_path(os.path.realpath(cwd))
        if real_cwd not in cwd_candidates:
            cwd_candidates.append(real_cwd)
    except OSError:
        pass
    for norm_cwd in cwd_candidates:
        if norm == norm_cwd:
            return []
        prefix = norm_cwd.rstrip("/") + "/"
        if norm.startswith(prefix):
            rel = norm[len(prefix) :]
            return [p for p in rel.split("/") if p and p != "."]
    return [p for p in norm.split("/") if p and p != "."]


def check_normalized_path(raw_path: str, cwd: str = "", label: str = "") -> None:
    if not raw_path:
        return
    display = label or raw_path
    norm = normalize_path(raw_path)
    base = posixpath.basename(norm)
    base_lower = base.lower()
    full_parts = [p for p in norm.split("/") if p and p != "."]
    rel_parts = workspace_relative_parts(norm, cwd)

    if is_secret_env(base_lower):
        deny(f"Blocked secret env file: {display}")

    if is_secret_filename(base_lower):
        deny(f"Blocked sensitive credential file: {display}")

    if base_lower.endswith(DENIED_EXTENSIONS):
        deny(f"Blocked private key/certificate file: {display}")

    if base_lower in DENIED_LOCKFILES_LOWER:
        deny(f"Blocked generated lockfile (use package manager CLI instead): {base}")

    for seg in full_parts:
        if seg.lower() in DENIED_SENSITIVE_DIR_SEGMENTS_LOWER:
            deny(f"Blocked sensitive directory '{seg}' in path: {display}")

    for idx, seg in enumerate(rel_parts):
        seg_lower = seg.lower()
        if seg_lower in DENIED_BUILD_DIR_SEGMENTS_LOWER:
            deny(f"Blocked directory segment '{seg}' in path: {display}")
        if seg_lower in DENIED_ROOT_BUILD_DIRS_LOWER:
            ancestors_lower = {p.lower() for p in rel_parts[:idx]}
            if not (ancestors_lower & SOURCE_PARENT_DIRS_LOWER):
                deny(f"Blocked build output directory '{seg}' in path: {display}")

    joined_lower = "/" + "/".join(p.lower() for p in rel_parts) + "/"
    for sub in DENIED_SUBPATHS_LOWER:
        if f"/{sub}/" in joined_lower:
            deny(f"Blocked Unity generated directory '{sub}' in path: {display}")


def check_path(raw_path: str, cwd: str) -> None:
    if not raw_path:
        return
    check_normalized_path(raw_path, cwd=cwd)
    expanded = os.path.expanduser(raw_path.strip())
    candidate = expanded if os.path.isabs(expanded) else os.path.join(cwd or os.getcwd(), expanded)
    try:
        abs_cand = os.path.abspath(candidate)
        real = os.path.realpath(candidate)
        if real != abs_cand:
            check_normalized_path(real, cwd=cwd, label=f"{raw_path} -> {real}")
    except OSError:
        pass


def split_shell_segments(cmd: str) -> list:
    """Split shell command on unquoted control operators, stripping comments and extracting $(...) / `...`."""
    segments = []
    subshells = []
    buf = []
    i = 0
    n = len(cmd)
    in_single = False
    in_double = False
    at_word_start = True

    while i < n:
        ch = cmd[i]

        if in_single:
            buf.append(ch)
            if ch == "'":
                in_single = False
            i += 1
            at_word_start = False
            continue

        if in_double:
            if ch == "\\" and i + 1 < n:
                buf.append(ch)
                buf.append(cmd[i + 1])
                i += 2
                continue
            if ch == "$" and i + 1 < n and cmd[i + 1] == "(":
                inner, end_idx = extract_cmd_subst(cmd, i + 2)
                subshells.append(inner)
                buf.append(cmd[i:end_idx])
                i = end_idx
                continue
            if ch == "`":
                inner, end_idx = extract_backtick(cmd, i + 1)
                subshells.append(inner)
                buf.append(cmd[i:end_idx])
                i = end_idx
                continue
            buf.append(ch)
            if ch == '"':
                in_double = False
            i += 1
            at_word_start = False
            continue

        # Unquoted context
        if ch == "\\" and i + 1 < n:
            buf.append(ch)
            buf.append(cmd[i + 1])
            i += 2
            at_word_start = False
            continue
        if ch == "'":
            in_single = True
            buf.append(ch)
            i += 1
            at_word_start = False
            continue
        if ch == '"':
            in_double = True
            buf.append(ch)
            i += 1
            at_word_start = False
            continue
        if ch == "#" and at_word_start:
            while i < n and cmd[i] != "\n":
                i += 1
            continue
        if ch == "$" and i + 1 < n and cmd[i + 1] == "(":
            inner, end_idx = extract_cmd_subst(cmd, i + 2)
            subshells.append(inner)
            buf.append(cmd[i:end_idx])
            i = end_idx
            at_word_start = False
            continue
        if ch == "`":
            inner, end_idx = extract_backtick(cmd, i + 1)
            subshells.append(inner)
            buf.append(cmd[i:end_idx])
            i = end_idx
            at_word_start = False
            continue

        if ch in (";", "\n"):
            seg = "".join(buf).strip()
            if seg:
                segments.append(seg)
            buf = []
            i += 1
            at_word_start = True
            continue
        if ch == "&" and i + 1 < n and cmd[i + 1] == "&":
            seg = "".join(buf).strip()
            if seg:
                segments.append(seg)
            buf = []
            i += 2
            at_word_start = True
            continue
        if ch == "|":
            seg = "".join(buf).strip()
            if seg:
                segments.append(seg)
            buf = []
            i += 2 if (i + 1 < n and cmd[i + 1] == "|") else 1
            at_word_start = True
            continue

        buf.append(ch)
        at_word_start = ch in (" ", "\t", "(", ")")
        i += 1

    seg = "".join(buf).strip()
    if seg:
        segments.append(seg)

    for sub in subshells:
        segments.extend(split_shell_segments(sub))
    return segments


def extract_cmd_subst(cmd: str, start: int) -> tuple:
    depth = 1
    i = start
    n = len(cmd)
    in_s = False
    in_d = False
    while i < n and depth > 0:
        ch = cmd[i]
        if in_s:
            if ch == "'":
                in_s = False
        elif in_d:
            if ch == "\\" and i + 1 < n:
                i += 2
                continue
            if ch == '"':
                in_d = False
        else:
            if ch == "\\" and i + 1 < n:
                i += 2
                continue
            if ch == "'":
                in_s = True
            elif ch == '"':
                in_d = True
            elif ch == "(":
                depth += 1
            elif ch == ")":
                depth -= 1
                if depth == 0:
                    return cmd[start:i], i + 1
        i += 1
    return cmd[start:], n


def extract_backtick(cmd: str, start: int) -> tuple:
    i = start
    n = len(cmd)
    while i < n:
        if cmd[i] == "\\" and i + 1 < n:
            i += 2
            continue
        if cmd[i] == "`":
            return cmd[start:i], i + 1
        i += 1
    return cmd[start:], n


def tokenize_shell_segment(seg: str) -> list:
    """De-quote/de-escape shell tokens so .e""nv and .e\\nv normalize cleanly to .env."""
    tokens = []
    buf = []
    has_token = False
    i = 0
    n = len(seg)
    in_single = False
    in_double = False

    while i < n:
        ch = seg[i]
        if in_single:
            if ch == "'":
                in_single = False
            else:
                buf.append(ch)
            has_token = True
            i += 1
            continue
        if in_double:
            if ch == "\\" and i + 1 < n and seg[i + 1] in ('"', "\\", "$", "`", "\n"):
                buf.append(seg[i + 1])
                i += 2
            elif ch == '"':
                in_double = False
                i += 1
            else:
                buf.append(ch)
                i += 1
            has_token = True
            continue

        if ch in (" ", "\t", "\r", "\n"):
            if has_token:
                tokens.append("".join(buf))
                buf = []
                has_token = False
            i += 1
            continue
        if ch in ("<", ">"):
            if has_token:
                tokens.append("".join(buf))
                buf = []
                has_token = False
            if i + 1 < n and seg[i + 1] == ch:
                tokens.append(ch + ch)
                i += 2
            else:
                tokens.append(ch)
                i += 1
            continue
        if ch == "'":
            in_single = True
            has_token = True
            i += 1
            continue
        if ch == '"':
            in_double = True
            has_token = True
            i += 1
            continue
        if ch == "\\" and i + 1 < n:
            buf.append(seg[i + 1])
            has_token = True
            i += 2
            continue

        buf.append(ch)
        has_token = True
        i += 1

    if has_token:
        tokens.append("".join(buf))
    return tokens


def parse_command_head(tokens: list) -> tuple:
    """Return (cmd_bin, remaining_args) skipping env assignments and shell wrappers."""
    i = 0
    n = len(tokens)
    while i < n:
        tok = tokens[i]
        if not tok:
            i += 1
            continue
        if re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", tok):
            i += 1
            continue
        base = posixpath.basename(tok.replace("\\", "/")).lower()
        if base in SHELL_WRAPPER_BINS:
            i += 1
            # Skip short flags on wrappers (e.g. sudo -u root, env -i)
            while i < n and tokens[i].startswith("-"):
                flag = tokens[i]
                i += 1
                if base in ("sudo", "env") and flag in ("-u", "-g", "-C"):
                    i += 1
            continue
        return base, tokens[i + 1 :]
    return "", []


def parse_git_subcommand(args: list) -> tuple:
    """Return (subcommand, sub_args) skipping global git flags."""
    i = 0
    n = len(args)
    while i < n:
        tok = args[i]
        if tok in GIT_FLAGS_WITH_VALUE:
            i += 2
            continue
        if tok.startswith("-"):
            i += 1
            continue
        return tok.lower(), args[i + 1 :]
    return "", []


def git_commit_message_value_indices(sub_args: list) -> set:
    """Return indices of -m/--message values (which are free-form text, not files or flags)."""
    msg_indices = set()
    i = 0
    n = len(sub_args)
    while i < n:
        tok = sub_args[i]
        if tok == "--":
            break
        if tok in ("-m", "--message"):
            if i + 1 < n:
                msg_indices.add(i + 1)
            i += 2
            continue
        if tok.startswith("--message="):
            msg_indices.add(i)
            i += 1
            continue
        # Combined short flags ending in m (e.g., -am "msg" or -m"msg")
        if re.match(r"^-[a-zA-Z]+$", tok) and "m" in tok:
            if tok.endswith("m") and i + 1 < n:
                msg_indices.add(i + 1)
                i += 2
                continue
        i += 1
    return msg_indices


def is_destructive_rm_target(tok: str) -> bool:
    if not tok:
        return False
    return bool(
        re.match(
            r"^(?:/+\*?|~(?:/\*?)?|\$HOME(?:/\*?)?|\$\{HOME\}(?:/\*?)?|\.{1,2}(?:/\*?)?)$",
            tok,
        )
    )


def is_signing_allowed(cmd_bin: str, cmd_args: list) -> bool:
    if cmd_bin in ALLOWED_SIGNING_TOOLS:
        return True
    if cmd_bin == "openssl" and cmd_args:
        sub = cmd_args[0].lower()
        if sub in ALLOWED_OPENSSL_SIGNING_SUBCMDS and not any(
            a in ("-text", "-nodes", "-noout") for a in cmd_args[1:]
        ):
            return True
    return False


def check_shell_token_secret(tok: str, cmd_bin: str, signing_allowed: bool) -> None:
    if not tok or tok in ("<", "<<", ">", ">>"):
        return
    raw_pieces = [tok]
    if any(ch in tok for ch in " \t\n'\"()[]{};,"):
        raw_pieces.extend(re.findall(r"[^\s'\"`;&|<>()\[\]{},]+", tok))

    candidates = []
    for piece in raw_pieces:
        candidates.append(piece)
        if "=" in piece and not piece.startswith("=="):
            candidates.append(piece.split("=", 1)[1])

    for cand in candidates:
        if not cand:
            continue
        norm = normalize_path(cand)
        parts = [p.lower() for p in norm.split("/") if p and p != "."]
        for seg in parts:
            if seg in DENIED_SENSITIVE_DIR_SEGMENTS_LOWER:
                deny(f"Blocked shell access to sensitive directory '{seg}': {cand}")

        base = posixpath.basename(norm)
        base_lower = base.lower()
        if is_secret_env(base_lower):
            deny(f"Blocked shell access to secret env file: {base}")
        if is_secret_filename(base_lower):
            deny(f"Blocked shell access to sensitive credential file: {base}")
        if base_lower.endswith(DENIED_EXTENSIONS) and not signing_allowed:
            deny(
                f"Blocked shell access to key/cert file '{base}' via '{cmd_bin or 'shell'}' "
                "(only signing tools are permitted)."
            )


def check_command(cmd: str, _depth: int = 0) -> None:
    if not cmd or _depth > 4:
        return

    for seg in split_shell_segments(cmd):
        tokens = tokenize_shell_segment(seg)
        if not tokens:
            continue
        cmd_bin, cmd_args = parse_command_head(tokens)

        # Recurse into inline shell invocations (sh -c, bash -lc, zsh -c, etc.)
        if cmd_bin in ("sh", "bash", "zsh", "dash", "ksh"):
            for idx, arg in enumerate(cmd_args):
                if arg == "--":
                    break
                if re.match(r"^-[a-zA-Z]*c[a-zA-Z]*$", arg) and idx + 1 < len(cmd_args):
                    check_command(cmd_args[idx + 1], _depth=_depth + 1)
                    break

        # 1 & 2. Git-specific safety rules
        if cmd_bin == "git":
            git_subcmd, sub_args = parse_git_subcommand(cmd_args)
            msg_indices = (
                git_commit_message_value_indices(sub_args)
                if git_subcmd in ("commit", "tag")
                else set()
            )

            # 1. Ban git hook bypasses (--no-verify, and -n before -m on git commit)
            after_dd = False
            for idx, arg in enumerate(sub_args):
                if arg == "--":
                    after_dd = True
                    continue
                if after_dd or idx in msg_indices:
                    continue
                if arg == "--no-verify":
                    deny("Blocked '--no-verify': fix failing git hooks instead of bypassing them.")
                if git_subcmd == "commit" and re.match(r"^-[a-ln-zA-Z]*n", arg):
                    deny("Blocked 'git commit -n' (--no-verify): fix failing git hooks instead of bypassing them.")

            # 2. Ban all git force pushes (flags, --mirror, or +refspec)
            if git_subcmd == "push":
                after_dd = False
                for arg in sub_args:
                    if arg == "--":
                        after_dd = True
                        continue
                    if not after_dd:
                        if (
                            arg == "--mirror"
                            or arg == "--force"
                            or arg.startswith("--force-")
                            or re.match(r"^-[a-zA-Z]*f[a-zA-Z]*$", arg)
                        ):
                            deny("Blocked git force-push: run force pushes manually if truly required.")
                    if arg.startswith("+") and len(arg) > 1:
                        deny("Blocked git force-push (+refspec): run force pushes manually if truly required.")

            # 4 (git commit/tag): scan all args EXCEPT -m/--message text values
            if git_subcmd in ("commit", "tag"):
                for idx, arg in enumerate(sub_args):
                    if idx in msg_indices:
                        continue
                    check_shell_token_secret(arg, cmd_bin, signing_allowed=False)
                continue

        # 3. Ban destructive recursive rm targeting root, home, or current/parent workspace dir
        if cmd_bin == "rm":
            has_recursive = False
            targets = []
            after_dd = False
            for arg in cmd_args:
                if not after_dd and arg == "--":
                    after_dd = True
                    continue
                if not after_dd and arg.startswith("-"):
                    if arg == "--recursive" or re.match(r"^-[a-zA-Z]*[rR][a-zA-Z]*$", arg):
                        has_recursive = True
                else:
                    targets.append(arg)
            if has_recursive and any(is_destructive_rm_target(t) for t in targets):
                deny("Blocked destructive recursive delete targeting root, home, or workspace directory.")

        # 4. Ban shell access to secret env files, sensitive dirs/files, and non-signing key/cert access
        signing_allowed = is_signing_allowed(cmd_bin, cmd_args)
        for tok in tokens:
            check_shell_token_secret(tok, cmd_bin, signing_allowed=signing_allowed)


def extract_paths(args: dict) -> list:
    found = []
    for key in (
        "Path",
        "DirectoryPath",
        "SearchPath",
        "SearchDirectory",
        "path",
        "file_path",
        "filePath",
        "target_file",
        "TargetFile",
        "AbsolutePath",
    ):
        val = args.get(key)
        if isinstance(val, str):
            found.append(val)
    for key in ("Paths", "paths", "files"):
        val = args.get(key)
        if isinstance(val, list):
            found.extend(x for x in val if isinstance(x, str))
    return found


def main() -> None:
    try:
        raw_stdin = sys.stdin.read()
        if not raw_stdin.strip():
            deny("pre-tool-guard failed closed: empty stdin payload")
        payload = json.loads(raw_stdin)
    except Exception as exc:
        deny(f"pre-tool-guard failed closed: invalid JSON ({exc})")

    if not isinstance(payload, dict):
        deny("pre-tool-guard failed closed: payload is not a JSON object")

    cwd = payload.get("cwd") if isinstance(payload.get("cwd"), str) else os.getcwd()
    tool_call = payload.get("toolCall") if isinstance(payload.get("toolCall"), dict) else {}
    tool_name = tool_call.get("name") or payload.get("tool_name") or ""
    args = tool_call.get("args")
    if not isinstance(args, dict):
        args = payload.get("tool_input") if isinstance(payload.get("tool_input"), dict) else {}

    if tool_name in FILE_PATH_TOOLS:
        for p in extract_paths(args):
            check_path(p, cwd)
    elif tool_name == "run_command":
        cmd = args.get("CommandLine") or args.get("command") or args.get("cmd") or ""
        if isinstance(cmd, str):
            check_command(cmd)

    allow_passthrough()


if __name__ == "__main__":
    try:
        main()
    except SystemExit:
        raise
    except Exception as exc:
        print(json.dumps({"decision": "deny", "reason": f"pre-tool-guard failed closed: {exc}"}))
        sys.exit(0)
PY

if [[ -z "${PY_SCRIPT:-}" ]]; then
  fail_closed "empty guard script"
fi

python3 -c "$PY_SCRIPT" || fail_closed "python3 runtime error"
