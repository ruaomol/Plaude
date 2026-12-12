import AppKit
import PiKit

/// A book of lazy, native-font measured pages. Keep UTF-16 offsets into the
/// original response; never split graphemes, trim content or paginate a whole
/// long response just to display its first page.
@MainActor final class ClawdReplyPages:ObservableObject {
    @Published private(set) var text=""
    @Published private(set) var index=0
    @Published private(set) var hasNext=false
    private(set) var source=""
    private var input=""
    private var fileRevision=""
    private var raw:NSString=""
    private var identifier=""
    private var starts=[0]
    private var end=0
    private var font:CGFloat=12
    private var width:CGFloat=128
    private var height:CGFloat=96
    private var nativeFont:NSFont?
    private var lineSpacing:CGFloat?
    var hasPrevious:Bool { index>0 }
    var consumedUTF16:Int { end }

    func update(_ value:String,id:String,font:CGFloat,width:CGFloat,height:CGFloat,files:[LocalArtifact]=[],nativeFont:NSFont?=nil,lineSpacing:CGFloat?=nil) {
        let geometry=self.font != font || self.width != width || self.height != height || self.nativeFont != nativeFont || self.lineSpacing != lineSpacing
        let revision=files.map(\.revision).joined(separator:"|")
        guard identifier != id || input != value || fileRevision != revision || geometry else { return }
        let display=input == value && fileRevision == revision ? source:ClawdReplyText.display(value,files:files)
        let reset=identifier != id || geometry || !display.hasPrefix(source)
        identifier=id;input=value;fileRevision=revision;source=display;raw=display as NSString;self.font=font;self.width=width;self.height=height
        self.nativeFont=nativeFont;self.lineSpacing=lineSpacing
        if reset { starts=[0];index=0;end=0 }
        render()
    }
    func next() {
        guard hasNext else { return }
        if starts.count<=index+1 { starts.append(end) } else { starts[index+1]=end }
        index += 1;render()
    }
    func previous() { guard index>0 else { return };index -= 1;render() }
    private func render() {
        let start=starts[index]
        guard start<raw.length else { text="";end=start;hasNext=false;return }
        let range=raw.rangeOfComposedCharacterSequences(for:NSRange(location:start,length:min(1024,raw.length-start)))
        let chars=Array(raw.substring(with:range).prefix(512))
        var low=1,high=chars.count
        while low<high {
            let mid=(low+high+1)/2
            if ClawdBubblePages.height(String(chars.prefix(mid)),size:font,width:width,nativeFont:nativeFont,lineSpacing:lineSpacing)<=height { low=mid } else { high=mid-1 }
        }
        // Prefer a nearby word/paragraph boundary while retaining every space.
        if low<chars.count,let boundary=Array(chars.prefix(low).enumerated()).last(where: { $0.offset>=max(1,low*3/4) && "\n ，。！？,.!?".contains($0.element) }) { low=boundary.offset+1 }
        let page=String(chars.prefix(low))
        if text != page { text=page }
        end=start+(page as NSString).length;hasNext=end<raw.length
    }
}
