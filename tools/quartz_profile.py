#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 CoreTensor Inc.
# SPDX-License-Identifier: CERN-OHL-S-2.0
#
"""Quartz CPU profile query tool.

Reads rtl/profiles.toml and outputs profile data for Makefile
and GHDL synthesis consumption.

Usage:
    python3 tools/quartz_profile.py q500 --march       # rv32imafc_zicsr
    python3 tools/quartz_profile.py q500 --ghdl-flags   # -gG_RVC=true -gG_FPU=true ...
    python3 tools/quartz_profile.py q500 --name          # Quartz Q500
    python3 tools/quartz_profile.py --list               # q100 q300 q500
"""

import argparse
import os
import sys

# Python 3.11+ has tomllib in stdlib; older versions need tomli
try:
    import tomllib
except ModuleNotFoundError:
    try:
        import tomli as tomllib
    except ModuleNotFoundError:
        # Inline minimal TOML parser for environments without tomli
        tomllib = None


def _parse_toml_fallback(path):
    """Minimal TOML parser for profiles.toml structure.

    Handles only the subset used by profiles.toml: top-level tables,
    string/int/bool values, and dotted sub-tables.
    """
    result = {}
    current_section = None
    current_subsection = None

    with open(path, "r") as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith("#"):
                continue

            # [section] or [section.subsection]
            if line.startswith("[") and line.endswith("]"):
                parts = line[1:-1].split(".", 1)
                current_section = parts[0].strip()
                if current_section not in result:
                    result[current_section] = {}
                if len(parts) == 2:
                    current_subsection = parts[1].strip()
                    if current_subsection not in result[current_section]:
                        result[current_section][current_subsection] = {}
                else:
                    current_subsection = None
                continue

            # key = value
            if "=" in line:
                key, _, val = line.partition("=")
                key = key.strip()
                val = val.strip()

                # Parse value
                if val.startswith('"') and val.endswith('"'):
                    parsed = val[1:-1]
                elif val == "true":
                    parsed = True
                elif val == "false":
                    parsed = False
                else:
                    try:
                        parsed = int(val)
                    except ValueError:
                        parsed = val

                if current_subsection and current_section:
                    result[current_section][current_subsection][key] = parsed
                elif current_section:
                    result[current_section][key] = parsed

    return result


def load_profiles():
    """Load profiles.toml from the standard location."""
    # Find profiles.toml relative to this script
    script_dir = os.path.dirname(os.path.abspath(__file__))
    repo_root = os.path.dirname(script_dir)
    toml_path = os.path.join(repo_root, "rtl", "profiles.toml")

    if not os.path.exists(toml_path):
        print(f"Error: {toml_path} not found", file=sys.stderr)
        sys.exit(1)

    if tomllib is not None:
        with open(toml_path, "rb") as f:
            return tomllib.load(f)
    else:
        return _parse_toml_fallback(toml_path)


def get_extensions(prof):
    """Derive supported ISA extensions from profile march + generics."""
    exts = set()
    march = prof.get("march", "")
    # Parse ISA letters from march string (e.g. "rv32imafc_zicsr" → "imafc")
    isa = march.split("_")[0].lstrip("rv").lstrip("0123456789")
    for ch in isa:
        exts.add(ch.upper())
    generics = prof.get("generics", {})
    if generics.get("G_PMP_ENTRIES", 0) > 0:
        exts.add("PMP")
    if generics.get("G_CLIC", False):
        exts.add("CLIC")
    return exts


def load_toml(path):
    """Load a TOML file."""
    if tomllib is not None:
        with open(path, "rb") as f:
            return tomllib.load(f)
    else:
        return _parse_toml_fallback(path)


def get_test_names(prof, repo_root):
    """Return test names from testdata.toml filtered by profile extensions."""
    exts = get_extensions(prof)
    toml_path = os.path.join(repo_root, "tests", "testdata.toml")
    data = load_toml(toml_path)
    tests = data.get("test", [])
    names = []
    for t in tests:
        reqs = set(t.get("requires", []))
        if reqs.issubset(exts):
            names.append(t["name"])
    # RVC tests from isa/c_*.S
    import glob
    rvc_dir = os.path.join(repo_root, "tests", "isa")
    has_c = "C" in exts
    for path in sorted(glob.glob(os.path.join(rvc_dir, "c_*.S"))):
        if has_c:
            names.append(os.path.basename(path).replace('.S', ''))
    return names


def ghdl_value(val):
    """Convert a Python value to GHDL -g flag syntax."""
    if isinstance(val, bool):
        return "true" if val else "false"
    return str(val)


def vhdl_value(val):
    """Convert a Python value to VHDL generic literal."""
    if isinstance(val, bool):
        return "true" if val else "false"
    return str(val)


def gen_synth_wrapper(prof, output_path):
    """Generate a VHDL synthesis wrapper that hardcodes profile generics.

    The ghdl-yosys plugin doesn't support runtime generic overrides,
    so we generate a wrapper entity that instantiates quartz_ecp5_top
    with the profile's generics hardcoded.
    """
    generics = prof.get("generics", {})
    lines = [
        "-- Auto-generated profile synthesis wrapper (do not edit)",
        "-- Generated by tools/quartz_profile.py --synth-wrapper",
        "library ieee;",
        "use ieee.std_logic_1164.all;",
        "",
        "entity quartz_ecp5_profile_top is",
        "    port (",
        "        sys_clk  : in  std_logic;",
        "        pll_lock : in  std_logic;",
        "        led_o    : out std_logic_vector(7 downto 0)",
        "    );",
        "end entity quartz_ecp5_profile_top;",
        "",
        "architecture wrap of quartz_ecp5_profile_top is",
        "begin",
        "    u_inner : entity work.quartz_ecp5_top",
        "        generic map (",
    ]
    gen_lines = []
    for k, v in generics.items():
        gen_lines.append(f"            {k} => {vhdl_value(v)}")
    lines.append(",\n".join(gen_lines))
    lines += [
        "        )",
        "        port map (",
        "            sys_clk  => sys_clk,",
        "            pll_lock => pll_lock,",
        "            led_o    => led_o",
        "        );",
        "end architecture wrap;",
        "",
    ]
    with open(output_path, "w") as f:
        f.write("\n".join(lines))
    print(f"Generated {output_path}", file=sys.stderr)


def main():
    parser = argparse.ArgumentParser(description="Query Quartz CPU profiles")
    parser.add_argument("profile", nargs="?", help="Profile name (e.g. q100, q300, q500)")
    parser.add_argument("--list", action="store_true", help="List all profile names")
    parser.add_argument("--march", action="store_true", help="Print -march string")
    parser.add_argument("--ghdl-flags", action="store_true", help="Print GHDL -g flags")
    parser.add_argument("--name", action="store_true", help="Print profile display name")
    parser.add_argument("--description", action="store_true", help="Print profile description")
    parser.add_argument("--extensions", action="store_true", help="Print supported extensions")
    parser.add_argument("--test-names", action="store_true",
                        help="Print filtered test names for profile")
    parser.add_argument("--synth-wrapper", metavar="OUTPUT",
                        help="Generate VHDL synthesis wrapper with hardcoded generics")

    args = parser.parse_args()
    profiles = load_profiles()

    if args.list:
        for name in sorted(profiles.keys()):
            print(name)
        return

    if not args.profile:
        parser.error("profile name required (or use --list)")

    if args.profile not in profiles:
        print(f"Error: unknown profile '{args.profile}'", file=sys.stderr)
        print(f"Available: {' '.join(sorted(profiles.keys()))}", file=sys.stderr)
        sys.exit(1)

    prof = profiles[args.profile]

    if args.march:
        print(prof["march"])
    elif args.ghdl_flags:
        generics = prof.get("generics", {})
        flags = [f"-g{k}={ghdl_value(v)}" for k, v in generics.items()]
        print(" ".join(flags))
    elif args.name:
        print(prof["name"])
    elif args.description:
        print(prof["description"])
    elif args.extensions:
        print(" ".join(sorted(get_extensions(prof))))
    elif args.synth_wrapper:
        gen_synth_wrapper(prof, args.synth_wrapper)
    elif args.test_names:
        script_dir = os.path.dirname(os.path.abspath(__file__))
        repo_root = os.path.dirname(script_dir)
        names = get_test_names(prof, repo_root)
        print(" ".join(names))
    else:
        # Default: print all info
        print(f"Profile: {prof['name']}")
        print(f"Description: {prof['description']}")
        print(f"March: {prof['march']}")
        generics = prof.get("generics", {})
        print(f"Generics: {' '.join(f'{k}={ghdl_value(v)}' for k, v in generics.items())}")


if __name__ == "__main__":
    main()
