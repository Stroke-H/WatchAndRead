#!/bin/sh
# Safe to call repeatedly: supervise.py holds a process-wide flock.
mkdir -p /var/log /var/run
setsid /usr/bin/python3 /opt/watchandread-sharepool/phone/supervise.py </dev/null >/var/log/watchandread-sharepool-bootstrap.log 2>&1 &
