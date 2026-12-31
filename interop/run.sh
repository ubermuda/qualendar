set -eu
mkdir /tmp/profile
touch /tmp/log
python3 /peer.py &
peer=$!
timeout 50 xvfb-run -a thunderbird -no-remote -profile /tmp/profile > /tmp/log 2>&1 || true
grep QUALENDAR /tmp/log || tail -35 /tmp/log
grep -q 'QUALENDAR PASS' /tmp/log
wait "$peer"
