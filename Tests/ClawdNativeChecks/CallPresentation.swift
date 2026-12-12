import Foundation
import PiKit
@testable import Plaude

@main struct CallPresentationChecks {
    static func main() {
        for (old,new,head) in [("打开我桌面上的应", "打开我桌面上的应用", "打开我桌面上的应"),
                                ("我想看别站的视频", "我想看B站的视频", "我想看"),
                                ("play Deep see", "play DeepSeek", "play Deep"),
                                ("東京にい", "東京に行きたい", "東京に"),
                                ("测试👩🏽‍💻吧", "测试👩🏽‍💻吗", "测试👩🏽‍💻"),
                                ("旧句子", "new phrase", "")] {
            let revision=ClawdCallTextRevision(previous:old,current:new)
            precondition(revision.stable == head && revision.stable+revision.changed == new,"A native revision lost text or repainted its stable prefix")
        }
        var stage=ClawdCallPresentation()
        stage.partial("我想聊聊")
        precondition(stage.content == .recognizing("我想聊聊"))
        stage.confirm("我想聊聊今天的工作",at:10)
        stage.beginReply()
        precondition(stage.content == .recognized("我想聊聊今天的工作"))
        stage.reveal("好，我们慢慢说。",at:10.2)
        precondition(stage.content == .reply("好，我们慢慢说。"))
        stage.advance(at:90)
        precondition(stage.content == .reply("好，我们慢慢说。"),"Last reply vanished into idle water")
        stage.beginInput()
        precondition(stage.content == .signal)
        let inputOwner=stage.messageID
        stage.partial("新的用户消息")
        stage.reveal("旧回复迟到的片段",at:95);stage.advance(at:96)
        precondition(stage.content == .recognizing("新的用户消息") && stage.messageID == inputOwner,"An obsolete reply replaced current recognition")
        stage.confirm("新的用户消息",at:97)
        stage.reveal("仍然迟到的旧回复",at:98)
        precondition(stage.content == .recognized("新的用户消息"),"A confirmed user message accepted an unadmitted reply")
        stage.beginReply(retainInput:false)
        precondition(stage.content == .thinking,"An application event replayed the previous user's words")
        stage.reveal("本轮回复",at:99)
        precondition(stage.messageID != inputOwner && stage.content == .reply("本轮回复"))
        stage.beginInput()
        stage.confirm("A longer recognized sentence must stay readable while the model works.",at:100)
        stage.beginReply();stage.advance(at:180)
        precondition(stage.content == .recognized("A longer recognized sentence must stay readable while the model works."),"Thinking erased the confirmed utterance")
        stage.reveal("Of course.",at:180)
        precondition(stage.content == .reply("Of course."))
        stage.reset();stage.beginReply();stage.reveal("喂，我在。",at:200)
        precondition(stage.content == .reply("喂，我在。"),"System greeting was unnecessarily delayed")
        var envelope=ClawdCallEnvelope()
        for _ in 0..<48 { envelope.append(0) }
        precondition(envelope.samples.allSatisfy { $0==0 },"Silence generated a fake wave")
        for _ in 0..<48 { envelope.append(0.08) }
        precondition(envelope.value(at:0.5)>0.9)
        for _ in 0..<96 { envelope.append(0) }
        precondition(envelope.value(at:0.5)<0.0001,"Silent wave never settled")
        var selection=ClawdCallWaveSelection()
        for index in 0..<30 {
            let time=Double(index),old=selection.selected,before=selection.weights(at:time)
            selection.vary(at:time)
            precondition(selection.selected != old && zip(before,selection.weights(at:time)).allSatisfy{abs($0-$1)<0.000001},"A waveform repeated immediately or jumped at a style boundary")
            precondition(abs(selection.weights(at:time+0.24).reduce(0,+)-1)<0.000001)
        }
        let profiles=ClawdCallWaveStyle.allCases.map { style in (0..<40).map { style.value(Double($0)/39,2.7) } }
        for i in profiles.indices {
            precondition(profiles[i].allSatisfy{$0.isFinite && abs($0)<=1.001})
            for j in profiles.indices where j>i { precondition(zip(profiles[i],profiles[j]).map{abs($0-$1)}.reduce(0,+)>1,"Two listening styles are indistinguishable") }
        }
        let preface=TranscriptItem(id:"preface",kind:.assistant,text:"去睡吧，晚安。")
        let tool=TranscriptItem(id:"ending",kind:.tool,title:"end_voice_call")
        for text in ["去","去睡吧，晚安。"] {
            precondition(CompanionReplyProjection.text([preface,tool,.init(kind:.assistant,text:text)]) == "去睡吧，晚安。","Tool boundary repeated or garbled speech")
        }
        precondition(CompanionReplyProjection.text([preface,tool,.init(kind:.assistant,text:"你明天再来吧。")]) == "去睡吧，晚安。\n\n你明天再来吧。","A different final answer was discarded")
        let first=TranscriptItem(kind:.assistant,text:"晚安。"),second=TranscriptItem(kind:.assistant,text:"好，挂了。")
        let accepted=TranscriptItem(kind:.tool,title:"end_voice_call",status:"completed",content:[.object(["type":.string("content"),"content":.object(["type":.string("text"),"text":.string("{\"ending_after_reply\":true}")])])])
        precondition(CompanionReplyProjection.text([first,tool,second],streaming:true) == "晚安。","Extra infrastructure speech leaked before the result")
        precondition(CompanionReplyProjection.text([first,accepted,second]) == "晚安。","Call concluded with multiple farewells")
        let wire=TranscriptItem(kind:.tool,title:"end_voice_call",status:"completed",content:[.object(["type":.string("content"),"content":.object(["type":.string("text"),"text":.string("end_voice_call result\n- **ending_after_reply:** True")])])])
        precondition(CompanionReplyProjection.text([first,wire,second]) == "晚安。","Original ACP field presentation lost the native end receipt")
        let now=Date(timeIntervalSince1970:100)
        precondition(!ClawdCallReportGate.canReport(lastInput:now.addingTimeInterval(-0.9),lastReply:.distantPast,now:now))
        precondition(!ClawdCallReportGate.canReport(lastInput:.distantPast,lastReply:now.addingTimeInterval(-2),now:now))
        precondition(ClawdCallReportGate.canReport(lastInput:now.addingTimeInterval(-2),lastReply:now.addingTimeInterval(-4),now:now))
        var transcript=Transcript()
        transcript.user(CompanionDialogue.backgroundResult(id:"task",admissionID:"admission",inputID:"input",title:"任务",status:"completed",result:"已完成"))
        precondition(transcript.items.last?.kind == .notice && transcript.items.last?.isDialogueBoundary == true)
        let quoted="正文只是引用\n状态: cancelled\n\"status\":\"error\""
        let event=CompanionDialogue.backgroundResult(id:"task",admissionID:"admission",inputID:"input",title:"同名任务",status:"completed",result:quoted)
        let payload=try! JSONDecoder().decode(JSON.self,from:Data(event[event.firstIndex(of:"{")!...].utf8))
        precondition(payload["status"].string == "completed" && payload["result"].string == quoted && payload["admission_id"].string == "admission" && payload["input_id"].string == "input","Task result text changed the receipt's status or execution identity")
        // A chunk crossing sentence boundaries must complete only the text
        // before that boundary; an unfinished word in its tail stays pending.
        var segments=ClawdCallSegments()
        precondition(segments.append("Hello. Neww") == [.delta("Hello.",0),.complete(0),.delta(" Neww",1)])
        precondition(segments.append("ord！好") == [.delta("ord！",1),.complete(1),.delta("好",2)])
        precondition(segments.finish() == [.complete(2)] && segments.finish().isEmpty)
        print("PASS: readable confirmed input, immediate ready reply, persistent last reply, instant greeting, ordered segment flushes, quiet result handoff and event provenance")
    }
}
