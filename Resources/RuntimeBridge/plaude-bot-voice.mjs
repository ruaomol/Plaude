import { Type } from "typebox";
import { StringEnum } from "@earendil-works/pi-ai";

// Only loaded by the desktop Bot foreground. No destination or task prompt is
// accepted from the model; the active call provides both original user intent
// and the canonical Bot / room, and returns an actual admission receipt.
export default function register(pi) {
  const definitions = [
    ["bot_voice_work", "交给当前同事或当前群组", "Use when the user explicitly asks to delegate or start collaboration. This submits the user's original request to the current Bot/room. A receipt means accepted, not finished.", Type.Object({}, {additionalProperties:false})],
    ["bot_voice_control_work", "查看或停止通话交给的工作", "Use status on request. Cancel only work started from this call and only when explicitly requested. Never approve work from voice.", Type.Object({action:StringEnum(["status","cancel"])}, {additionalProperties:false})]
  ];
  for (const [name,label,description,parameters] of definitions) {
    pi.registerTool({
      name,label,description,parameters,executionMode:"sequential",
      async execute(_id,args,signal,_update,ctx) {
        if(ctx.mode!=="rpc") throw new Error("This tool needs the live Bot call.");
        const value=await ctx.ui.input("plaude-bot-voice-v1:"+JSON.stringify({name,args}),"",{signal,timeout:30000});
        if(!value) throw new Error("The Bot call or its turn has ended.");
        const reply=JSON.parse(value);
        return {content:[{type:"text",text:reply.text}],isError:reply.ok!==true,details:{state:reply.state}};
      }
    });
  }
}
