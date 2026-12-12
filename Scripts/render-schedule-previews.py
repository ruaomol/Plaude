"""Render the actual native template views, outside the shipping app, for visual QA."""
from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parents[1]
theme=(root/'Sources/Plaude/Theme.swift').read_text().split('struct QuietButton:')[0]
scheduled=(root/'Sources/Plaude/ScheduledTasksView.swift').read_text()
model=scheduled[scheduled.index('struct ScheduledTemplate:'):scheduled.index('struct ScheduledTasksView:')]
card=scheduled[scheduled.index('private struct ScheduledTemplateCard:'):scheduled.index('private struct StopwatchBody:')]
# Test fixture only: render the pointer/focus endpoint without synthesizing input.
card=card.replace('@ViewState private var hovered = false','@ViewState private var hovered = true')
source=theme+'\n'+(root/'Sources/Plaude/ReferenceIconMetrics.swift').read_text()+'\n'+(root/'Sources/Plaude/CDSIcon.swift').read_text()+'\n'+model+'\n'+card+'\n'+(root/'Sources/Plaude/ScheduledTemplatePreview.swift').read_text()+r'''
@main struct RenderSchedulePreviews {
 @MainActor static func main() throws {
  let app = NSApplication.shared
  for dark in [false,true] {
   let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
   app.appearance = appearance
   appearance.performAsCurrentDrawingAppearance {
    let content = LazyVGrid(columns: [GridItem(.fixed(300)),GridItem(.fixed(300))],spacing:16) {
      ForEach(ScheduledTemplate.all) { template in ScheduledTemplateCard(template:template) {} }
    }.padding(24).background(Theme.canvas).environment(\.colorScheme,dark ? .dark : .light)
    let renderer = ImageRenderer(content:content);renderer.scale=2
    if let image=renderer.nsImage, let tiff=image.tiffRepresentation, let bitmap=NSBitmapImageRep(data:tiff), let png=bitmap.representation(using:.png,properties:[:]) {
     try! png.write(to:URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent(dark ? "schedule-previews-dark.png" : "schedule-previews-light.png"))
    }
   }
  }
 }
}
'''
with tempfile.TemporaryDirectory(prefix='plaude-template-render-') as tmp:
 source_path=Path(tmp)/'render.swift';source_path.write_text(source)
 binary=Path(tmp)/'render'
 subprocess.run(['xcrun','swiftc','-parse-as-library',str(source_path),'-o',str(binary)],check=True)
 subprocess.run([str(binary),str(root/'Artifacts')],check=True)
