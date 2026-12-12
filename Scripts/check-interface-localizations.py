#!/usr/bin/env python3
"""Keep the single native/web UI dictionary complete and format-safe."""
import json,re,subprocess,tempfile
from pathlib import Path
root=Path(__file__).resolve().parents[1]
data=json.loads((root/'Resources/InterfaceTranslations.json').read_text())
assert set(data['en-US'])==set(data['ja-JP'])
# Native printf arguments must be preserved across languages. Braced web
# interpolation is handled separately by the renderer's localization tests.
pattern=re.compile(r'%(?:(?:\d+)\$)?(?:lld|ld|@|d|f|s)')
for locale in ['en-US','ja-JP']:
 for key,value in data[locale].items():
  assert sorted(pattern.findall(key))==sorted(pattern.findall(value)),(locale,key,value)
missing={}
call=re.compile(r'(?:Text|Button|Label|TextField|Toggle|Picker|Menu|DisclosureGroup|accessibilityLabel|help|heading|row|settingsButton|emptyState|scopeButton|ClawdSettingsRow|ClawdSettingsDisclosure|ClawdSettingsToggle|ClawdSettingsEntry|ClawdSettingsSlider|ui|label|text|format)\(\s*"((?:\\.|[^"\\])*)"')
for file in (root/'Sources/Plaude').glob('*.swift'):
 for key in call.findall(file.read_text()):
  if re.search('[\u4e00-\u9fff]',key) and '\\(' not in key and key not in data['en-US']:
   missing.setdefault(str(file.relative_to(root)),[]).append(key)
for file in (root/'Web/ChatSurface').glob('*.jsx'):
 for key in re.findall(r"ui\(\s*[\"']([^\"']+)[\"']",file.read_text()):
  if re.search('[\u4e00-\u9fff]',key) and key not in data['en-US']:
   missing.setdefault(str(file.relative_to(root)),[]).append(key)
assert not missing,missing
with tempfile.TemporaryDirectory() as tmp:
 subprocess.run(['python3',str(root/'Scripts/build-localizations.py'),tmp],check=True)
 for folder in ['zh-Hans','en','ja']:
  subprocess.run(['plutil','-lint',str(Path(tmp)/(folder+'.lproj')/'Localizable.strings')],check=True,capture_output=True)
print(f"PASS: {len(data['en-US'])} shared English/Japanese UI keys; format argument parity, native literal coverage and three valid generated catalogs")
