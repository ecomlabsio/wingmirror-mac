"""Offline contract test. The generated copy cannot contact a running panel."""
import json
from pathlib import Path
import subprocess
import tempfile

source = Path(__file__).with_name("assistant-session.sh").read_text()
assert source.count("/usr/bin/curl") == 1
with tempfile.TemporaryDirectory() as folder:
    root = Path(folder)
    script = root / "assistant-session.sh"
    script.write_text(source.replace("/usr/bin/curl", "record"))
    (root / "record").write_text("""#!/bin/sh
printf '%s\\n' "$@" END >> calls
case "$*" in */card) printf %s "$CARD" ;; *) printf %s "$STATUS" ;; esac
""")
    (root / "record").chmod(0o700)

    def run(*args, expected=0, port="7399", status="204", card="200"):
        calls = root / "calls"
        calls.write_text("")
        env = dict(PATH=folder, WINGMIRROR_PORT=port, STATUS=status, CARD=card)
        result = subprocess.run(["/bin/sh", script, *args], cwd=root, env=env, capture_output=True)
        assert result.returncode == expected, (args, result)
        requests = []
        for call in calls.read_text().split("END\n")[:-1]:
            argv = call.splitlines()
            assert argv[:6] == ["-q", "--silent", "--noproxy", "*", "--proto", "=http"]
            assert "-L" not in argv and "--location" not in argv
            assert argv[-1] == f"http://127.0.0.1:{port}/hooks/agent/{args[0]}" + ("/card" if requests else "")
            requests.append(json.loads(argv[argv.index("--data-binary") + 1]))
        return requests

    for agent, app in [("dot", "ChatGPT"), ("grok-bot", "Grok Bot")]:
        for event, fields in [
            ("working", dict(state="running", activity="Reported working")),
            ("needs-input", dict(state="idle")), ("stopped", dict(state="idle")),
            ("done", dict(state="completed")), ("clear", dict(ended=True))
        ]:
            session, notice = run(agent, "job-1", event)
            assert session == dict(session_id="Reported · job-1", **fields)
            if event == "needs-input":
                assert notice == dict(id="wm.session.job-1", title="Needs input · job-1",
                                      text=f"Reported update. Open {app} for details.", ttl_seconds=600)
            else:
                assert notice == dict(id="wm.session.job-1", remove=True)
    for args in [(), ("dot", "a"), ("duet", "a", "working"), ("dot", "a", "approve"),
                 ("dot", "a", "working", "55")]:
        assert not run(*args, expected=2)
    for label in ["", "-job", "a b", "A", "a/b", "a\n", 'a"', "a" * 33]:
        assert not run("dot", label, "done", expected=2)
    for invalid in ["", "0", "001", "65536", "8@host", "8/path"]:
        assert not run("dot", "a", "done", expected=2, port=invalid)
    assert len(run("dot", "a", "done", expected=1, status="302")) == 1
    assert len(run("dot", "a", "done", expected=1, card="429")) == 2
print("Assistant session contracts passed offline.")
