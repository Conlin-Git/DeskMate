"""Local cloth blend keys, measured on the 30 Hz built-in clips.
Run with python3 Tools/bake_denim_folds.py Resources/Clothing/jeans-folds.bin.
Column order is the first/last key of a fold, its peak weight, and falloff
in frames. Values below zero specify relaxation steps at the shared seam.
"""
import math
import plistlib
from pathlib import Path
import sys

folds = {
    'Breakdance_Ending_2': [(172,173,.14,4)],
    'Breakdance_Footwork_To_Idle_2': [(205,206,-12,4)],
    'Breakdance_Freeze_Var_1': [(69,73,.23,5)],
    'Breakdance_Freezes': [(118,119,-12,4)],
    'Dancing_3': [(57,59,.32,5)],
    'Hip_Hop_Dancing_16': [(118,119,.13,4)],
    'Hip_Hop_Dancing_9': [(8,9,.12,3)],
    'Northern_Soul_Floor_Combo': [(45,46,.32,4),(144,146,-58,5),(185,186,-45,4),
                                   (208,210,-22,4),(216,219,.12,3)],
    'Samba_Dancing_3': [(217,218,-12,4)],
    'Snake_Hip_Hop_Dance': [(20,24,-42,4),(40,49,-18,6)],
}
tracks={}
for name, intervals in folds.items():
    keys=[0.]*(max(b+r for a,b,w,r in intervals)+1)
    for a,b,w,r in intervals:
        for i in range(max(0,a-r+1),b+r):
            keys[i]+=w*(.5+.5*math.cos(math.pi*max(a-i,i-b,0)/r))
    tracks[name]=keys
Path(sys.argv[1]).write_bytes(plistlib.dumps(tracks,fmt=plistlib.FMT_BINARY))
