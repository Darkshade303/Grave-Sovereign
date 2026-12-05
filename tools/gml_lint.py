"""gml_lint.py — static checks for the Grave Sovereign GML code (Step 04). Standard library only.

Usage (PowerShell, any folder):
    python tools\\gml_lint.py                 lint scripts/ and objects/ of this project
    python tools\\gml_lint.py --root <dir>    lint another project root (a folder with scripts/ and/or objects/)
    python tools\\gml_lint.py --selftest      check every rule against tools/fixtures/lint/
    python tools\\gml_lint.py --quiet         print errors only (plus the summary)

Output: `path:line: ID message`, then `lint: N errors, M warnings (F files)`. Exit code 1 on any error.

Rules (Master Brief §4, §6, §7):
  L01 error  bracket / brace / parenthesis balance (strings and comments ignored)
  L02 error  duplicate global function / constructor / macro / enum names across files
  L03 error  call to a function with a project prefix (§6) that is never defined
  L04 error  deprecated or removed function
  L05 error  variable or parameter named after a built-in (x, y, health, speed, ...)
  L06 error  random()/irandom()/choose()/... outside scr_debug* / scr_dev* scripts, unless the line carries
             `// lint:allow-random <reason>`
  L07 warn   public function (no `__` in its name) without `/// @function`, `@param` or `@returns`
  L08 warn   TODO without a step tag; every TODO is listed in tools/out/todo_inventory.md
  L09 warn   file longer than 1,500 lines
  L10 error  a GML keyword / operator word used as a struct field (`div: 2`, `_s.mod`), or an assignment to `.id`
             (Feather GM1100 / GM1012 / GM1008: the IDE refuses to compile it); use another name or `[$ "id"]`
"""
from __future__ import annotations

import argparse
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FIXTURES = Path(__file__).resolve().parent / "fixtures" / "lint"
INVENTORY = Path(__file__).resolve().parent / "out" / "todo_inventory.md"

MAX_LINES = 1500

# Master Brief §6 prefix registry (function names that start with these must be project functions).
PROJECT_PREFIXES = (
    "log_", "assert_", "rng_", "evt_", "sched_", "data_", "util_",
    "input_", "cam_", "render_", "rq_", "asset_", "anim_", "save_", "dev_", "con_", "selftest_",
    "map_", "chunk_", "world_", "zone_", "bld_", "clock_", "weather_", "light_", "nav_",
    "actor_", "stats_", "combat_", "status_", "ai_", "spawn_", "spell_", "tree_", "legion_", "corpse_", "soul_",
    "item_", "inv_", "equip_", "loot_", "craft_", "shop_", "econ_", "ui_", "hud_", "font_",
    "sim_", "town_", "npc_", "rep_", "crime_", "raid_", "fire_", "chron_",
    "quest_", "guild_", "dlg_", "cut_", "story_", "aud_", "home_",
)

# GameMaker built-ins that happen to start with a project prefix.
BUILTIN_PREFIXED = {
    "font_add", "font_add_sprite", "font_add_sprite_ext", "font_delete", "font_exists", "font_get_bold",
    "font_get_first", "font_get_fontname", "font_get_italic", "font_get_last", "font_get_name", "font_get_size",
    "font_get_texture", "font_get_uvs", "font_get_info", "font_replace_sprite", "font_replace_sprite_ext",
    "font_set_cache_size", "font_texture_page_size", "font_enable_sdf", "font_sdf_spread", "font_get_sdf_enabled",
    "font_get_sdf_spread", "font_enable_effects", "font_cache_glyph",
    "asset_get_index", "asset_get_type", "asset_get_ids", "asset_get_tags", "asset_has_tags", "asset_add_tags",
    "asset_remove_tags", "asset_clear_tags",
}

DEPRECATED = {
    "array_length_1d", "array_length_2d", "array_height_2d", "execute_string", "execute_file", "instance_create",
    "variable_local_exists", "variable_local_get", "variable_local_set", "sound_play", "sound_stop", "sound_loop",
    "background_add", "draw_background", "object_event_add", "string_byte_at_deprecated", "ds_list_find_value_ext",
    "external_define", "external_call", "show_message_async_deprecated", "game_set_speed_deprecated",
}

BUILTIN_VARS = {
    "x", "y", "xstart", "ystart", "xprevious", "yprevious", "speed", "direction", "hspeed", "vspeed", "gravity",
    "gravity_direction", "friction", "id", "depth", "layer", "visible", "solid", "persistent", "alarm", "health",
    "score", "lives", "room", "object_index", "sprite_index", "mask_index", "image_index", "image_speed",
    "image_alpha", "image_angle", "image_blend", "image_xscale", "image_yscale", "image_number", "path_index",
    "path_position", "path_speed", "timeline_index", "instance_count", "argument", "argument_count",
}

RANDOM_FAMILY = ("random", "random_range", "irandom", "irandom_range", "choose", "randomize", "randomise",
                 "random_set_seed", "random_get_seed")

RE_FUNC = re.compile(r"^function\s+([A-Za-z_]\w*)\s*\(([^)]*)\)\s*(constructor)?", re.M)
RE_MACRO = re.compile(r"^\s*#macro\s+([A-Za-z_]\w*)", re.M)
RE_ENUM = re.compile(r"^\s*enum\s+([A-Za-z_]\w*)", re.M)
RE_CALL = re.compile(r"(?<![\w.$])([A-Za-z_]\w*)\s*\(")
RE_VAR = re.compile(r"\bvar\s+([^;\n]*)")
RE_TODO = re.compile(r"TODO(\(step-(\d+)\))?")
ALLOW_RANDOM = "lint:allow-random"


@dataclass
class Issue:
    path: str
    line: int
    rule: str
    level: str
    msg: str

    def text(self) -> str:
        return f"{self.path}:{self.line}: {self.rule} {self.msg}"


@dataclass
class SourceFile:
    path: Path
    rel: str
    text: str
    code: str                      # strings and comments blanked (same length, newlines kept)
    lines: list[str] = field(default_factory=list)
    is_script: bool = True


def strip_code(text: str) -> str:
    """Blank out comments and string literals, keeping offsets and newlines."""
    out = list(text)
    i, n = 0, len(text)

    def blank(a: int, b: int) -> None:
        for k in range(a, min(b, n)):
            if out[k] != "\n":
                out[k] = " "

    while i < n:
        c = text[i]
        nxt = text[i + 1] if i + 1 < n else ""
        if c == "/" and nxt == "/":
            j = text.find("\n", i)
            j = n if j < 0 else j
            blank(i, j)
            i = j
        elif c == "/" and nxt == "*":
            j = text.find("*/", i + 2)
            j = n if j < 0 else j + 2
            blank(i, j)
            i = j
        elif c == "@" and nxt in "\"'":
            q = nxt
            j = text.find(q, i + 2)
            j = n if j < 0 else j + 1
            blank(i, j)
            i = j
        elif c == "$" and nxt == "\"":
            j = i + 2
            while j < n and text[j] != "\"" and text[j] != "\n":
                j += 2 if text[j] == "\\" else 1
            blank(i, j + 1)
            i = j + 1
        elif c == "\"":
            j = i + 1
            while j < n and text[j] != "\"" and text[j] != "\n":
                j += 2 if text[j] == "\\" else 1
            blank(i, j + 1)
            i = j + 1
        else:
            i += 1
    return "".join(out)


def line_of(text: str, offset: int) -> int:
    return text.count("\n", 0, offset) + 1


def load_files(root: Path) -> list[SourceFile]:
    files: list[SourceFile] = []
    for sub, is_script in (("scripts", True), ("objects", False)):
        base = root / sub
        if not base.is_dir():
            continue
        for p in sorted(base.rglob("*.gml")):
            text = p.read_text(encoding="utf-8-sig")
            rel = p.relative_to(root).as_posix()
            files.append(SourceFile(p, rel, text, strip_code(text), text.split("\n"), is_script))
    return files


def top_level_offsets(code: str) -> list[int]:
    """Brace depth at every offset is expensive; return depth array sampled per line start instead."""
    depth = 0
    per_line = [0]
    for ch in code:
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
        elif ch == "\n":
            per_line.append(depth)
    return per_line


# ---------------------------------------------------------------------------------------------- rules

def rule_l01(f: SourceFile, issues: list[Issue]) -> None:
    pairs = {")": "(", "]": "[", "}": "{"}
    stack: list[tuple[str, int]] = []
    line = 1
    for ch in f.code:
        if ch == "\n":
            line += 1
        elif ch in "([{":
            stack.append((ch, line))
        elif ch in ")]}":
            if not stack or stack[-1][0] != pairs[ch]:
                opened = f" (open '{stack[-1][0]}' from line {stack[-1][1]})" if stack else ""
                issues.append(Issue(f.rel, line, "L01", "error", f"unexpected '{ch}'{opened}"))
                return
            stack.pop()
    if stack:
        ch, ln = stack[-1]
        issues.append(Issue(f.rel, ln, "L01", "error", f"'{ch}' is never closed"))


def collect_definitions(files: list[SourceFile]) -> tuple[dict[str, list[tuple[str, int, str]]], set[str]]:
    """Global names -> [(file, line, kind)], plus every function name defined anywhere (incl. nested)."""
    defs: dict[str, list[tuple[str, int, str]]] = {}
    any_func: set[str] = set()
    for f in files:
        depth_at = top_level_offsets(f.code)
        for m in re.finditer(r"^[ \t]*function\s+([A-Za-z_]\w*)\s*\(", f.code, re.M):
            any_func.add(m.group(1))
        if not f.is_script:
            continue
        for m in RE_FUNC.finditer(f.code):
            ln = line_of(f.code, m.start())
            if depth_at[ln - 1] != 0:
                continue
            kind = "constructor" if m.group(3) else "function"
            defs.setdefault(m.group(1), []).append((f.rel, ln, kind))
        for m in RE_MACRO.finditer(f.code):
            defs.setdefault(m.group(1), []).append((f.rel, line_of(f.code, m.start()), "macro"))
        for m in RE_ENUM.finditer(f.code):
            defs.setdefault(m.group(1), []).append((f.rel, line_of(f.code, m.start()), "enum"))
    return defs, any_func


def rule_l02(defs: dict[str, list[tuple[str, int, str]]], issues: list[Issue]) -> None:
    for name, where in sorted(defs.items()):
        if len(where) < 2:
            continue
        first = where[0]
        for rel, ln, kind in where[1:]:
            issues.append(Issue(rel, ln, "L02", "error",
                                f"{kind} '{name}' is also defined at {first[0]}:{first[1]} ({first[2]})"))


def rule_l03(f: SourceFile, known: set[str], issues: list[Issue]) -> None:
    for m in RE_CALL.finditer(f.code):
        name = m.group(1)
        if not name.startswith(PROJECT_PREFIXES) or name in known or name in BUILTIN_PREFIXED:
            continue
        before = f.code[max(0, m.start() - 9):m.start()]
        if re.search(r"function\s*$", before):
            continue
        issues.append(Issue(f.rel, line_of(f.code, m.start()), "L03", "error",
                            f"call to undefined function '{name}'"))


def rule_l04(f: SourceFile, issues: list[Issue]) -> None:
    for m in RE_CALL.finditer(f.code):
        if m.group(1) in DEPRECATED:
            issues.append(Issue(f.rel, line_of(f.code, m.start()), "L04", "error",
                                f"deprecated/removed function '{m.group(1)}'"))


def rule_l05(f: SourceFile, issues: list[Issue]) -> None:
    for m in RE_VAR.finditer(f.code):
        decl = m.group(1)
        depth = 0
        part_start = 0
        names = []
        for k, ch in enumerate(decl + ","):
            if ch in "([{":
                depth += 1
            elif ch in ")]}":
                depth -= 1
            elif ch == "," and depth == 0:
                part = decl[part_start:k].strip()
                nm = re.match(r"([A-Za-z_]\w*)", part)
                if nm:
                    names.append(nm.group(1))
                part_start = k + 1
        for nm in names:
            if nm in BUILTIN_VARS:
                issues.append(Issue(f.rel, line_of(f.code, m.start()), "L05", "error",
                                    f"local variable named after the built-in '{nm}'"))
    for m in re.finditer(r"\bfunction\s*[A-Za-z_]?\w*\s*\(([^)]*)\)", f.code):
        for p in m.group(1).split(","):
            nm = re.match(r"\s*([A-Za-z_]\w*)", p)
            if nm and nm.group(1) in BUILTIN_VARS:
                issues.append(Issue(f.rel, line_of(f.code, m.start()), "L05", "error",
                                    f"parameter named after the built-in '{nm.group(1)}'"))


def rule_l06(f: SourceFile, issues: list[Issue]) -> None:
    name = Path(f.rel).name
    if f.is_script and (name.startswith("scr_debug") or name.startswith("scr_dev")):
        return
    pat = re.compile(r"(?<![\w.$])(" + "|".join(RANDOM_FAMILY) + r")\s*\(")
    for m in pat.finditer(f.code):
        ln = line_of(f.code, m.start())
        if ALLOW_RANDOM in f.lines[ln - 1]:
            continue
        issues.append(Issue(f.rel, ln, "L06", "error",
                            f"'{m.group(1)}()' in sim/content code: use an rng_* stream "
                            f"(or add '// {ALLOW_RANDOM} <reason>')"))


def rule_l07(f: SourceFile, issues: list[Issue]) -> None:
    # Test-case functions in *selftests scripts are documented by their registration list.
    if not f.is_script or Path(f.rel).stem.endswith("selftests"):
        return
    depth_at = top_level_offsets(f.code)
    for m in RE_FUNC.finditer(f.code):
        name, params = m.group(1), m.group(2)
        ln = line_of(f.code, m.start())
        if depth_at[ln - 1] != 0 or "__" in name:
            continue
        doc = []
        k = ln - 2
        while k >= 0 and f.lines[k].lstrip().startswith("///"):
            doc.append(f.lines[k])
            k -= 1
        doc_text = "\n".join(doc)
        if "@function" not in doc_text:
            issues.append(Issue(f.rel, ln, "L07", "warn", f"public function '{name}' has no /// @function doc"))
            continue
        # Parameters: documented either by @param lines or by the signature in the @function line, whose
        # argument count must match the real one (catches stale docs).
        real_n = len([p for p in params.split(",") if p.strip()])
        sig = re.search(r"@function\s+[A-Za-z_]\w*\s*\(([^)]*)\)", doc_text)
        if "@param" not in doc_text:
            if sig is None:
                if real_n:
                    issues.append(Issue(f.rel, ln, "L07", "warn", f"'{name}' has parameters but no @param"))
            else:
                doc_n = len([p for p in re.sub(r"[\[\]]", "", sig.group(1)).split(",") if p.strip()])
                if doc_n != real_n:
                    issues.append(Issue(f.rel, ln, "L07", "warn",
                                        f"'{name}': @function lists {doc_n} argument(s), the function has {real_n}"))
        body = function_body(f.code, m.end())
        if re.search(r"\breturn\s+[^;\s]", body) and "@returns" not in doc_text and "@return" not in doc_text:
            issues.append(Issue(f.rel, ln, "L07", "warn", f"'{name}' returns a value but has no @returns"))


def function_body(code: str, start: int) -> str:
    """Text of the {...} block that starts at or after `start`, without nested function bodies."""
    i = code.find("{", start)
    if i < 0:
        return ""
    depth = 0
    for j in range(i, len(code)):
        if code[j] == "{":
            depth += 1
        elif code[j] == "}":
            depth -= 1
            if depth == 0:
                body = code[i:j + 1]
                return re.sub(r"function\s*\([^)]*\)\s*\{[^{}]*\}", "", body)
    return code[i:]


def rule_l08(f: SourceFile, issues: list[Issue], todos: list[tuple[str, str, int, str]]) -> None:
    code_lines = f.code.split("\n")
    for idx, raw in enumerate(f.lines):
        for m in RE_TODO.finditer(raw):
            cl = code_lines[idx] if idx < len(code_lines) else ""
            if m.start() < len(cl) and cl[m.start()] != " ":
                continue                      # not inside a comment (e.g. an identifier)
            step = m.group(2)
            text = raw[m.start():].strip()
            todos.append((f"step-{int(step):02d}" if step else "untagged", f.rel, idx + 1, text))
            if not step:
                issues.append(Issue(f.rel, idx + 1, "L08", "warn", "TODO without a step tag (write TODO(step-NN))"))


def rule_l09(f: SourceFile, issues: list[Issue]) -> None:
    n = len(f.lines)
    if n > MAX_LINES:
        issues.append(Issue(f.rel, n, "L09", "warn", f"file has {n} lines (limit {MAX_LINES}): split it"))


def write_inventory(todos: list[tuple[str, str, int, str]]) -> None:
    INVENTORY.parent.mkdir(parents=True, exist_ok=True)
    groups: dict[str, list[tuple[str, int, str]]] = {}
    for step, rel, ln, text in todos:
        groups.setdefault(step, []).append((rel, ln, text))
    out = ["# TODO inventory", "", "Generated by `tools/gml_lint.py` (rule L08). Do not edit.", ""]
    if not groups:
        out.append("No TODOs.")
    for step in sorted(groups):
        out.append(f"## {step} ({len(groups[step])})")
        out.append("")
        for rel, ln, text in sorted(groups[step]):
            out.append(f"- `{rel}:{ln}` {text.replace('`', '')}")
        out.append("")
    INVENTORY.write_text("\n".join(out), encoding="utf-8", newline="\n")


KEYWORD_FIELDS = ("div", "mod", "and", "or", "xor", "not", "then", "begin", "end", "if", "else", "while", "do",
                  "until", "for", "repeat", "switch", "case", "default", "break", "continue", "return", "exit",
                  "with", "var", "globalvar", "function", "constructor", "new", "delete", "static", "try",
                  "catch", "finally", "throw", "enum")
_KW = "|".join(KEYWORD_FIELDS)
_KW_LIT = "|".join(k for k in KEYWORD_FIELDS if k not in ("case", "default"))
RE_KW_DOT = re.compile(r"[A-Za-z_0-9)\]]\.(" + _KW + r")\b")
RE_KW_LIT = re.compile(r"[{,]\s*(" + _KW_LIT + r")\s*:(?!=)")       # case / default excluded: `switch (x) { case 1:`
RE_ID_SET = re.compile(r"[A-Za-z_0-9)\]]\.id\s*=(?!=)")


def rule_l10(f: SourceFile, issues: list[Issue]) -> None:
    for m in RE_KW_DOT.finditer(f.code):
        issues.append(Issue(f.rel, line_of(f.code, m.start()), "L10", "error", f"field named after the keyword '{m.group(1)}'"))
    for m in RE_KW_LIT.finditer(f.code):
        issues.append(Issue(f.rel, line_of(f.code, m.start()), "L10", "error", f"struct literal field named after the keyword '{m.group(1)}'"))
    for m in RE_ID_SET.finditer(f.code):
        issues.append(Issue(f.rel, line_of(f.code, m.start()), "L10", "error", "assignment to '.id' (read-only for Feather): use [$ \"id\"]"))


def lint(root: Path, inventory: bool = True) -> list[Issue]:
    files = load_files(root)
    issues: list[Issue] = []
    defs, any_func = collect_definitions(files)
    known = set(defs) | any_func | {"T"}
    todos: list[tuple[str, str, int, str]] = []
    for f in files:
        rule_l01(f, issues)
        rule_l03(f, known, issues)
        rule_l04(f, issues)
        rule_l05(f, issues)
        rule_l06(f, issues)
        rule_l07(f, issues)
        rule_l08(f, issues, todos)
        rule_l09(f, issues)
        rule_l10(f, issues)
    rule_l02(defs, issues)
    if inventory:
        write_inventory(todos)
    lint.file_count = len(files)  # type: ignore[attr-defined]
    return issues


# ---------------------------------------------------------------------------------------------- selftest

def selftest() -> int:
    """Each tools/fixtures/lint/<RULE>/bad must raise RULE; <RULE>/good must not."""
    if not FIXTURES.is_dir():
        print(f"FAIL  fixtures folder missing: {FIXTURES}")
        return 1
    failures = 0
    rules = sorted(p.name for p in FIXTURES.iterdir() if p.is_dir())
    for rule in rules:
        for kind, expect in (("bad", True), ("good", False)):
            root = FIXTURES / rule / kind
            if not root.is_dir():
                print(f"FAIL  {rule}/{kind}: fixture missing")
                failures += 1
                continue
            got = [i for i in lint(root, inventory=False) if i.rule == rule]
            ok = bool(got) == expect
            detail = f"{len(got)} {rule} issue(s)"
            print(f"{'PASS' if ok else 'FAIL'}  {rule}/{kind}: {detail}" + ("" if ok else f" (expected {'some' if expect else 'none'})"))
            if not ok:
                failures += 1
                for i in got:
                    print("      " + i.text())
    expected_rules = {f"L{k:02d}" for k in range(1, 11)}
    missing = sorted(expected_rules - set(rules))
    for r in missing:
        print(f"FAIL  {r}: no fixture")
        failures += 1
    total = len(rules) * 2 + len(missing)
    print(f"lint selftest: {total - failures} passed, {failures} failed")
    return 1 if failures else 0


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Grave Sovereign GML linter (Step 04)")
    ap.add_argument("--root", type=Path, default=ROOT, help="project root (default: this project)")
    ap.add_argument("--selftest", action="store_true", help="verify every rule against tools/fixtures/lint/")
    ap.add_argument("--quiet", action="store_true", help="print errors only, plus the summary")
    args = ap.parse_args(argv)
    if args.selftest:
        return selftest()
    root = args.root.resolve()
    issues = lint(root, inventory=(root == ROOT))
    errors = [i for i in issues if i.level == "error"]
    warns = [i for i in issues if i.level == "warn"]
    for i in sorted(issues, key=lambda i: (i.level != "error", i.path, i.line)):
        if args.quiet and i.level != "error":
            continue
        print(i.text())
    by_rule: dict[str, int] = {}
    for i in issues:
        by_rule[i.rule] = by_rule.get(i.rule, 0) + 1
    rules_txt = ", ".join(f"{k} {v}" for k, v in sorted(by_rule.items()))
    if root == ROOT:
        print(f"TODO inventory: {INVENTORY.relative_to(ROOT).as_posix()}")
    print(f"lint: {len(errors)} errors, {len(warns)} warnings ({lint.file_count} files)"  # type: ignore[attr-defined]
          + (f" [{rules_txt}]" if rules_txt else ""))
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
