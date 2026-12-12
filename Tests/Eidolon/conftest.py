from pathlib import Path
import sys, types
root=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(root/'Resources/Companion/Eidolon'))
import turn_taking
package=types.ModuleType('eidolon');package.turn_taking=turn_taking
sys.modules['eidolon']=package
sys.modules['eidolon.turn_taking']=turn_taking
