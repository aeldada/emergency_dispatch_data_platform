"""Weather-test helpers: reuse common.py but log to results/weather-tests-log.md."""
import common
from common import *  # noqa
common.LOG = common.RESULTS / "weather-tests-log.md"
log = common.log
DEFAULT_UA = "SFEmergencyResponseMonitor/0.1 (bootcamp capstone)"

def nws_user_agent():
    for p in common.ENV_CANDIDATES:
        if p.exists():
            for line in p.read_text().splitlines():
                k, _, v = line.partition("=")
                if k.strip() == "NWS_USER_AGENT" and v.strip().strip("'\""):
                    return v.strip().strip("'\""), f"NWS_USER_AGENT from {p}"
    return DEFAULT_UA, "default (NWS_USER_AGENT not found in .env)"
