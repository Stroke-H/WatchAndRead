"""Alpine/Android supervisor: one instance, isolated runtime, bounded logs, restart on failure."""
import fcntl
import logging
from logging.handlers import RotatingFileHandler
import os
from pathlib import Path
import signal
import subprocess
import time

ROOT = Path('/opt/watchandread-sharepool')
lock = open('/var/run/watchandread-sharepool.pid', 'a+')
try:
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
except BlockingIOError:
    raise SystemExit(0)
lock.seek(0)
lock.truncate()
lock.write(str(os.getpid()))
lock.flush()

logger = logging.getLogger('sharepool')
logger.setLevel(logging.INFO)
handler = RotatingFileHandler('/var/log/watchandread-sharepool.log', maxBytes=2_000_000, backupCount=2)
handler.setFormatter(logging.Formatter('%(asctime)s %(message)s'))
logger.addHandler(handler)
stopping = False
child = None


def stop(signum, frame):
    global stopping
    stopping = True
    if child and child.poll() is None:
        child.terminate()


signal.signal(signal.SIGTERM, stop)
signal.signal(signal.SIGINT, stop)

environment = os.environ.copy()
for line in Path('/etc/watchandread-sharepool.env').read_text().splitlines():
    if line and not line.startswith('#'):
        key, value = line.split('=', 1)
        environment[key] = value

command = ['/opt/watchandread-sharepool-venv/bin/python', '-m', 'uvicorn', 'app:app',
           '--host', '0.0.0.0', '--port', '8083', '--no-proxy-headers', '--no-access-log',
           '--timeout-graceful-shutdown', '10']
while not stopping:
    logger.info('Starting share pool API on port 8083')
    try:
        child = subprocess.Popen(command, cwd=ROOT, env=environment, user='watchandread',
                                 group='watchandread', stdout=subprocess.PIPE,
                                 stderr=subprocess.STDOUT, text=True)
        for line in child.stdout:
            logger.info(line.rstrip())
        result = child.wait()
        logger.info('API exited (status %s)', result)
    except Exception:
        logger.exception('Could not start API')
    if not stopping:
        time.sleep(2)
logger.info('Supervisor stopped')
