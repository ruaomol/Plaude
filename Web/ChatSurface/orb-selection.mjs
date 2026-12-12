import {SelectionController} from '../../Resources/Companion/OrbCordis/Source/selection-controller.ts';

// The retained host policy owns dedupe, pauses and focus restoration. Only its
// process, menu and timer ports are supplied by the existing native application.
export function createSelectionPolicy(ports){
 globalThis.process=Object.freeze({platform:'darwin',pid:ports.ownPid()});
 globalThis.setTimeout=(fn,ms)=>({id:ports.timer(fn,ms,false),unref(){}});
 globalThis.setInterval=(fn,ms)=>({id:ports.timer(fn,ms,true),unref(){}});
 globalThis.clearTimeout=globalThis.clearInterval=timer=>{if(timer)ports.clearTimer(timer.id);};
 const starter=()=>ports.start()?{
  // The retained C entry point reads comma-separated PIDs, not JSON brackets.
  stop:ports.stop,setExcludePids:pids=>ports.exclude(pids.join(',')),
  activatePid:ports.activate,lastFrontPid:ports.lastFront,
  setToolbarVisible:ports.toolbarVisible,
 }:undefined;
 return new SelectionController({
  enabled:ports.enabled,language:ports.language,setLanguage:ports.setLanguage,
  helperConnected:()=>true,helperPid:ports.ownPid,show:ports.show,hide:ports.hide,
  pointer:ports.pointer,attach:ports.attach,translate:ports.translate,
  openExternal:ports.openExternal,requestAccessibility:ports.trusted,
  accessibilityTrusted:ports.trusted,now:ports.now,
 },starter);
}
