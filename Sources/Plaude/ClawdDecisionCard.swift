import SwiftUI
import AppKit
import PiKit

/// A choice deck inside the original bubble: browse compact candidates, read
/// one complete answer, then confirm the collected choices in the answer dock.
struct ClawdDecisionCard:View {
    let content:ClawdBubbleContent
    @ObservedObject var model:ClawdBubbleModel
    @ViewState private var selected=Set<Int>()
    @ViewState private var cursor=0
    @ViewState private var own=false
    @ViewState private var editing=false
    @ViewState private var draft=""
    @ViewState private var editorHeight:CGFloat=64
    @ViewState private var focusInput=false
    @ViewState private var keyboardNavigating=false
    @FocusState private var focused:Bool
    private var m:ClawdSurfaceMetrics { model.metrics }
    private var font:CGFloat { max(12,m.font) }
    private var small:CGFloat { max(10,m.smallFont) }
    private var layout:ClawdDecisionLayout { .init(content:content,metrics:m,width:model.width,writing:custom) }
    private var custom:Bool { content.ownAnswer && (editing || content.choices.isEmpty) }
    private var typed:String { draft.trimmingCharacters(in:.whitespacesAndNewlines) }
    private var includesDraft:Bool { content.ownAnswer && (own || content.choices.isEmpty) && !typed.isEmpty }
    private var canSubmit:Bool { !selected.isEmpty || includesDraft }
    private func label(_ text:String)->String { InterfaceLanguage.text(text,locale:model.locale) }
    private func choose(_ index:Int,usingKeyboard:Bool=false) {
        cursor=index;editing=false;keyboardNavigating=usingKeyboard;model.sound?(.select)
        if content.multiple { if !selected.insert(index).inserted { selected.remove(index) } }
        else { selected=[index];own=false }
    }
    private func writeAnswer() {
        model.sound?(.select);own=true;editing=true;focusInput=true
        if !content.multiple { selected=[] }
    }
    private func submit() {
        guard canSubmit else { return }
        if content.permission != nil,let index=selected.first { model.answer?(content,index,nil);return }
        let values=selected.sorted().map { content.choices[$0] }+(includesDraft ? [typed]:[])
        model.answer?(content,nil,content.multiple ? .array(values.map(JSON.string)):.string(values[0]))
    }
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            header
            ScrollView(.vertical) {
                VStack(alignment:.leading,spacing:7) {
                    Text(content.text).font(ClawdTypography.font(font)).lineSpacing(3)
                        .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                        .frame(maxWidth:.infinity,alignment:.leading).accessibilityIdentifier("clawd.question.title")
                    if !content.detail.isEmpty {
                        Text(content.detail).font(ClawdTypography.font(small,small:true)).lineSpacing(2)
                            .foregroundStyle(ClawdChrome.secondary).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                    }
                }.padding(.trailing,3)
            }.scrollIndicators(.automatic).frame(height:layout.questionHeight)
            if !content.choices.isEmpty { candidates }
            if layout.readingHeight>0 {
                readingArea.id("reading:\(content.id):\(custom ? "own":String(cursor))")
                    .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            }
            answerDock
        }.foregroundStyle(ClawdChrome.ink)
            .focusable().focusEffectDisabled().focused($focused).onAppear { focused=true }
            .onChange(of:custom,initial:true) { _,writing in
                model.resizeDecision?(writing)
                if !writing { focused=false;DispatchQueue.main.async { focused=true } }
            }
            .onKeyPress { press in
                guard !custom,press.modifiers.intersection([.command,.control,.option]).isEmpty else { return .ignored }
                if press.key == .return { submit();return .handled }
                guard !content.choices.isEmpty else { return .ignored }
                if press.key == .downArrow || press.key == .rightArrow {
                    keyboardNavigating=true
                    if cursor<content.choices.count-1 { model.controlSound(.tick);cursor+=1 };return .handled
                }
                if press.key == .upArrow || press.key == .leftArrow {
                    keyboardNavigating=true
                    if cursor>0 { model.controlSound(.tick);cursor-=1 };return .handled
                }
                if press.characters == " " { choose(cursor,usingKeyboard:true);return .handled }
                if let n=Int(press.characters),n>0,n<=content.choices.count { choose(n-1,usingKeyboard:true);return .handled }
                return .ignored
            }
    }
    private var header:some View {
        HStack(spacing:5) {
            ClawdMenuIcon(symbol:.chat).frame(width:12,height:12)
            Text(label(content.permission != nil ? "等待你的确认":content.multiple ? "可选择多项":"选择一个回答"))
                .font(ClawdTypography.font(small,small:true))
            Spacer(minLength:4)
            ClawdButton { model.openConversation?() } label: {
                ClawdSymbol(kind:.open).frame(width:12,height:12).frame(width:22,height:22)
            }.buttonStyle(ClawdButtonStyle()).help(label("在主窗口查看")).accessibilityLabel(label("在主窗口查看"))
        }.foregroundStyle(ClawdChrome.secondary).frame(height:22)
    }
    private var candidates:some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                ClawdChoiceFlow(spacing:6) {
                    ForEach(content.choices.indices,id:\.self) { index in candidate(index).id("tab:\(content.id):\(index)") }

                }.padding(1)
            }.scrollIndicators(.automatic).frame(height:layout.candidatesHeight)
                .onChange(of:cursor) { _,index in proxy.scrollTo("tab:\(content.id):\(index)",anchor:.center) }
        }
    }
    private func candidate(_ index:Int)->some View {
        ClawdButton(sound:nil) { choose(index) } label: {
            HStack(spacing:6) {
                ClawdChoiceMark(multiple:content.multiple,selected:selected.contains(index),accent:model.providerSkin.bubbleAccent)
                Text(layout.captions[index]).foregroundStyle(ClawdChrome.ink)
            }.font(ClawdTypography.font(small,small:true)).padding(.horizontal,7).frame(height:layout.chipHeight)
        }.buttonStyle(ClawdChoiceTabStyle(active:keyboardNavigating && !custom && cursor==index,selected:selected.contains(index),accent:model.providerSkin.bubbleAccent)).fixedSize()
            .accessibilityLabel(content.choices[index]).accessibilityValue(selected.contains(index) ? label("已选择"):label("未选择"))
            .accessibilityIdentifier("clawd.question.option.\(index)")
    }
    @ViewBuilder private var readingArea:some View {
        if custom {
            VStack(alignment:.leading,spacing:6) {
                HStack(spacing:5) {
                    ClawdActivityIcon(kind:.write,reduced:true,skin:model.providerSkin).frame(width:12,height:12)
                    Text(label(content.multiple && !selected.isEmpty ? "补充你的回答":"写下你的回答"))
                        .font(ClawdTypography.font(small,small:true))
                }.foregroundStyle(ClawdChrome.secondary)
                // The input remains the bubble itself, never a nested card.
                ClawdQuickEditor(text:$draft,height:$editorHeight,placeholder:label("输入回答…"),submit:submit,
                    fontSize:font,minHeight:64,maxHeight:128,onReady:{ editor in
                        guard focusInput,editor.window?.isKeyWindow == true else { return }
                        focusInput=false;DispatchQueue.main.async { editor.window?.makeFirstResponder(editor) }
                    }).frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        } else if content.choices.indices.contains(cursor) {
            VStack(alignment:.leading,spacing:7) {
                HStack(spacing:5) {
                    ClawdSymbol(kind:.reply).frame(width:10,height:10)
                    Text("\(cursor+1) / \(content.choices.count)").font(ClawdTypography.font(small,small:true))
                    Spacer(minLength:5)
                }.foregroundStyle(ClawdChrome.secondary).frame(height:16)
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        Text(content.choices[cursor]).font(ClawdTypography.font(font)).lineSpacing(3)
                            .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                            .frame(maxWidth:.infinity,alignment:.leading).padding(.trailing,3).id("text:\(content.id):\(cursor)")
                            .accessibilityIdentifier("clawd.question.preview").accessibilityValue(content.choices[cursor])
                    }.scrollIndicators(.automatic)
                        .onChange(of:cursor) { _,index in proxy.scrollTo("text:\(content.id):\(index)",anchor:.top) }
                }
            }.padding(.leading,9)
                .overlay(alignment:.leading) { Rectangle().fill(ClawdChrome.line.opacity(0.7)).frame(width:1).padding(.vertical,1) }
        }
    }
    private var answerDock:some View {
        VStack(alignment:.leading,spacing:7) {
            ClawdChrome.line.opacity(0.6).frame(height:0.5)
            HStack(alignment:.center,spacing:7) {
                if !selected.isEmpty || includesDraft && !content.choices.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(spacing:6) {
                            ForEach(selected.sorted(),id:\.self) { index in
                                ClawdButton { selected.remove(index) } label: {
                                    HStack(spacing:4) {
                                        Text(layout.captions[index]).lineLimit(1).truncationMode(.tail)
                                            .frame(maxWidth:110,alignment:.leading)
                                        ClawdSymbol(kind:.close).frame(width:8,height:8).foregroundStyle(ClawdChrome.secondary)
                                    }.padding(.horizontal,4).frame(height:24)
                                }.buttonStyle(ClawdButtonStyle()).foregroundStyle(ClawdChrome.secondary)
                                    .accessibilityLabel(label("移除选项")+" \(index+1): "+content.choices[index])
                                    .accessibilityIdentifier("clawd.question.selected.\(index)")
                            }
                            if includesDraft && !content.choices.isEmpty {
                                ClawdButton { own=false;editing=false } label: {
                                    HStack(spacing:4) {
                                        ClawdActivityIcon(kind:.write,reduced:true,skin:model.providerSkin).frame(width:10,height:10)
                                        ClawdSymbol(kind:.close).frame(width:8,height:8)
                                    }.padding(.horizontal,4).frame(height:24)
                                }.buttonStyle(ClawdButtonStyle()).accessibilityLabel(label("移除补充回答"))
                                    .accessibilityIdentifier("clawd.question.selected.custom")
                            }
                        }.font(ClawdTypography.font(small,small:true))
                    }.scrollIndicators(.hidden).frame(maxWidth:.infinity,minHeight:24,maxHeight:24)
                } else {
                    if content.question != nil {
                        ClawdButton { model.answer?(content,nil,nil) } label: {
                            Text(label("跳过")).padding(.horizontal,5).frame(height:26)
                        }.buttonStyle(ClawdButtonStyle()).accessibilityIdentifier("clawd.question.skip")
                    }
                    Spacer(minLength:0)
                }
                if content.ownAnswer && !content.choices.isEmpty && !custom {
                    ClawdButton(sound:nil,action:writeAnswer) {
                        ClawdActivityIcon(kind:.write,reduced:true,skin:model.providerSkin).frame(width:15,height:15).frame(width:24,height:24)
                    }.buttonStyle(ClawdButtonStyle()).help(label("自己写")).accessibilityLabel(label("自己写"))
                        .accessibilityIdentifier("clawd.question.other")
                }
                ClawdButton(action:submit) {
                    CDSIcon(symbol:"ArrowReturn",size:13).modifier(ClawdIconFeedback()).frame(width:24,height:24)
                }.buttonStyle(ClawdButtonStyle(emphasis:.accent,skin:model.providerSkin))
                    .disabled(!canSubmit).accessibilityIdentifier("clawd.question.submit")
                    .accessibilityLabel(label("提交回答")).help(label("提交回答"))
            }.frame(height:26)
        }
    }
}

/// Small tabs are navigation/selection controls, not full-width answer cards.
private struct ClawdChoiceTabStyle:ButtonStyle {
    let active:Bool
    let selected:Bool
    var accent:Color = Theme.activity
    func makeBody(configuration:Configuration)->some View {
        Body(label:configuration.label,active:active,selected:selected,accent:accent,pressed:configuration.isPressed)
    }
    private struct Body<Label:View>:View {
        let label:Label
        let active:Bool
        let selected:Bool
        let accent:Color
        let pressed:Bool
        @Environment(\.plaudeReduceMotion) private var reduced
        var body:some View {
            label.background(RoundedRectangle(cornerRadius:6).fill(accent.opacity(selected ? 0.045:0)))
                .modifier(ReferenceControlFeedback(pressed:pressed,radius:6))
                .overlay {
                    RoundedRectangle(cornerRadius:6)
                        .stroke(active ? ClawdChrome.secondary:selected ? accent.opacity(0.5):ClawdChrome.line.opacity(0.8),lineWidth:active ? 1:0.5)
                        .allowsHitTesting(false)
                }
                .modifier(ClawdHoverFeedback())
                .animation(reduced ? nil:.easeOut(duration:0.12),value:selected)
        }
    }
}

/// The selected mark carries the meaning; cursor focus is a separate outline.
private struct ClawdChoiceMark:View {
    let multiple:Bool
    let selected:Bool
    var accent:Color = Theme.activity
    @Environment(\.plaudeReduceMotion) private var reduced
    var body:some View {
        ZStack {
            if multiple {
                RoundedRectangle(cornerRadius:2).stroke(selected ? accent:ClawdChrome.secondary.opacity(0.4),lineWidth:0.7)
                    .frame(width:9,height:9)
                CDSIcon(symbol:"Check",size:8).foregroundStyle(accent).opacity(selected ? 1:0)
                    .scaleEffect(selected ? 1:0.75)
            } else {
                Circle().fill(ClawdChrome.secondary.opacity(0.3)).frame(width:2.5,height:2.5).opacity(selected ? 0:1)
                CDSIcon(symbol:"Check",size:11).foregroundStyle(accent).opacity(selected ? 1:0)
                    .scaleEffect(selected ? 1:0.75)
            }
        }.frame(width:12,height:12).accessibilityHidden(true)
            .animation(reduced ? nil:.easeOut(duration:0.12),value:selected)
    }
}

/// Uses the same row calculation for native window sizing and SwiftUI layout.
struct ClawdChoiceFlow:Layout {
    var spacing:CGFloat=6
    static func arrange(_ sizes:[CGSize],width:CGFloat,spacing:CGFloat)->(positions:[CGPoint],height:CGFloat) {
        var positions:[CGPoint]=[],x:CGFloat=0,y:CGFloat=0,rowHeight:CGFloat=0
        for size in sizes {
            if x>0 && x+size.width>width+0.5 { x=0;y+=rowHeight+spacing;rowHeight=0 }
            positions.append(CGPoint(x:x,y:y));x+=size.width+spacing;rowHeight=max(rowHeight,size.height)
        }
        return (positions,y+rowHeight)
    }
    func sizeThatFits(proposal:ProposedViewSize,subviews:Subviews,cache:inout ())->CGSize {
        let width=proposal.width ?? 280
        return CGSize(width:width,height:Self.arrange(subviews.map { $0.sizeThatFits(.unspecified) },width:width,spacing:spacing).height)
    }
    func placeSubviews(in bounds:CGRect,proposal:ProposedViewSize,subviews:Subviews,cache:inout ()) {
        let sizes=subviews.map { $0.sizeThatFits(.unspecified) },result=Self.arrange(sizes,width:bounds.width,spacing:spacing)
        for index in subviews.indices { subviews[index].place(at:CGPoint(x:bounds.minX+result.positions[index].x,y:bounds.minY+result.positions[index].y),proposal:ProposedViewSize(sizes[index])) }
    }
}

@MainActor struct ClawdDecisionLayout {
    let questionHeight:CGFloat
    let candidatesHeight:CGFloat
    let readingHeight:CGFloat
    let chipHeight:CGFloat
    let captions:[String]
    let height:CGFloat
    init(content:ClawdBubbleContent,metrics m:ClawdSurfaceMetrics,width:CGFloat,writing:Bool=false) {
        let font=max(12,m.font),small=max(10,m.smallFont),available=max(80,width-m.padding*2-6)
        let chip=max(24,ceil(small*1.3)+10)
        let labels=content.choices.map { Self.caption($0,size:small,width:min(160,available-56)) }
        let sizes=labels.map { CGSize(width:Self.tabTextWidth($0,size:small)+32,height:chip) }
        let candidates=sizes.isEmpty ? 0:min(100,ClawdChoiceFlow.arrange(sizes,width:available-2,spacing:6).height+2)
        let detail=content.detail.isEmpty ? 0:min(40,ClawdBubblePages.height(content.detail,size:small,width:available))+7
        let question=min(80,max(font*1.4,ClawdBubblePages.height(content.text,size:font,width:available)+detail+2))
        let text=content.choices.map { ClawdBubblePages.height($0,size:font,width:available-13) }.max() ?? 0
        let hasLongAnswer=zip(content.choices,labels).contains { $0.0.trimmingCharacters(in:.whitespacesAndNewlines) != $0.1 }
        let showingInput=writing || content.choices.isEmpty && content.ownAnswer
        let reading=showingInput ? max(105,hasLongAnswer ? min(140,text+23):0):hasLongAnswer ? max(58,min(140,text+23)):0
        chipHeight=chip;captions=labels;candidatesHeight=candidates;questionHeight=question;readingHeight=reading
        height=m.padding*2+m.tailHeight+6+22+question+candidates+reading+34+CGFloat(2+(candidates>0 ? 1:0)+(reading>0 ? 1:0))*8
    }
    private static func tabTextWidth(_ text:String,size:CGFloat)->CGFloat {
        ceil((text as NSString).size(withAttributes:[.font:ClawdTypography.nsFont(size,small:true)]).width)
    }
    static func caption(_ text:String,size:CGFloat,width:CGFloat)->String {
        let clean=text.trimmingCharacters(in:.whitespacesAndNewlines)
        let first=clean.firstIndex { "，,。；;：:\n".contains($0) }
        let clause=first.map { String(clean[..<$0]) }.flatMap { $0.count>=4 ? $0:nil } ?? clean
        if Self.tabTextWidth(clause,size:size)<=width { return clause }
        var result=""
        for character in clause {
            if Self.tabTextWidth(result+String(character)+"…",size:size)>width { break }
            result.append(character)
        }
        return result+"…"
    }
}
