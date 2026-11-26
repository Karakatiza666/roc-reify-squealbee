#!/usr/bin/env python3
"""Runs one command and reports its wall time and peak memory as one JSON line.

Usage: measure.py OUT.json -- COMMAND [ARGS...]

  secs        wall time
  maxrss_kb   peak resident set of the largest process (as `/usr/bin/time -f %M`,
              which 05 §14 used)
  cgroup_peak_kb  peak memory of the whole cgroup this runs in (memory.peak), when
              the kernel exposes it; under scripts/capped.sh that is the build's own
              scope, so it counts every process of the build
  rc          the command's exit code

The command's output goes to this script's stdout and stderr unchanged.
"""
import json
import os
import resource
import subprocess
import sys
import time


def cgroup_peak_kb():
    try:
        with open('/proc/self/cgroup') as f:
            path = f.read().strip().split('::', 1)[1]
        with open('/sys/fs/cgroup' + path + '/memory.peak') as f:
            return int(f.read().strip()) // 1024
    except (OSError, IndexError, ValueError):
        return None


def main():
    if len(sys.argv) < 4 or sys.argv[2] != '--':
        print(__doc__, file=sys.stderr)
        return 2
    out = sys.argv[1]
    start = time.monotonic()
    rc = subprocess.call(sys.argv[3:])
    secs = time.monotonic() - start
    usage = resource.getrusage(resource.RUSAGE_CHILDREN)
    with open(out, 'w') as f:
        json.dump({'secs': round(secs, 2), 'maxrss_kb': usage.ru_maxrss, 'cgroup_peak_kb': cgroup_peak_kb(), 'rc': rc}, f)
        f.write('\n')
    return rc


if __name__ == '__main__':
    sys.exit(main())
