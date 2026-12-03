"""Render the two App Store profiles using the team supplied by the build environment."""
import os
from pathlib import Path
import plistlib
import sys

data = plistlib.loads(Path(__file__).with_name('ExportOptions.plist').read_bytes())
data['teamID'] = os.environ['TEAM_ID']
data['manageAppVersionAndBuildNumber'] = False
app_id = os.environ.get('APP_ID', 'com.hgsldswk.videomerge')
data['provisioningProfiles'] = {
    app_id: os.environ.get('APP_PROFILE', 'VideoMerge AppStore'),
    app_id + '.share': os.environ.get('SHARE_PROFILE', 'VideoMerge Share AppStore'),
}
sys.stdout.buffer.write(plistlib.dumps(data))
