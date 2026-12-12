import { existsSync, writeFileSync } from "node:fs";
import { createAssistantMessageEventStream } from "@earendil-works/pi-ai";
export default function(pi) {
 pi.registerProvider("fixture", {
   name:"Offline test",baseUrl:"http://127.0.0.1:1",apiKey:"test-only",api:"plaude-fixture",
   models:["test","vision"].map(id=>({id,name:"Fixture "+id,reasoning:false,input:id==="vision"?["text","image"]:["text"],cost:{input:0,output:0,cacheRead:0,cacheWrite:0},contextWindow:8192,maxTokens:512})),
   streamSimple(model,context) {
     const stream=createAssistantMessageEventStream()
     const input=JSON.stringify(context.messages.at(-1))
     const motion=input.match(/你 (fast )?fixture (\d+)/)
     const directory=process.env.PI_CODING_AGENT_DIR
     if(motion) writeFileSync(directory+"/prompt-"+motion[2],input)
     const retry=input.includes("verify-attachment")
     const tool=!retry && context.messages.at(-1)?.role==="user" && input.includes("use-read")
     const image=context.messages.at(-1)?.content?.find?.(x=>x.type==="image" && x.mimeType==="image/jpeg")
     const reply=motion ? "Fixture reply "+motion[2] : input.includes("capture-proof") && image && model.id==="vision" ? "JPEG "+image.data.length :
       input.includes("ocr-proof") && input.includes("PLAUDE") && !image && model.id==="test" ? "OCR received" :
       retry && input.includes("captured-content") ? "Restored file" : "Offline test response"
     const content=tool?[{type:"toolCall",id:"test-call",name:"read",arguments:{path:"fixture.txt"}}]:[{type:"text",text:reply}]
     const message={role:"assistant",api:model.api,provider:model.provider,model:model.id,timestamp:Date.now(),content,
      usage:{input:10,output:4,totalTokens:14,cacheRead:0,cacheWrite:0,cost:{input:0,output:0,total:0,cacheRead:0,cacheWrite:0}},stopReason:tool?"toolUse":"stop"}
     queueMicrotask(async()=>{
       stream.push({type:"start",partial:{...message,content:[]}})
       if(motion && !motion[1]) {
         const deadline=Date.now()+16000
         while(!existsSync(directory+"/release-"+motion[2]) && Date.now()<deadline) {
           await new Promise(resolve=>setTimeout(resolve,10))
         }
       }
       stream.push({type:"done",reason:message.stopReason,message})
       stream.end()
     })
     return stream
   }
 })
}
