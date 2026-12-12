import{createModRuntime}from'./mods-runtime.mjs';
let runtime,serial=Promise.resolve(),dirty=false,requestID=0;const pending=new Map();
const request=(operation,value)=>new Promise((resolve,reject)=>{const id=String(++requestID);pending.set(id,{resolve,reject});postMessage({operation,value,id});});
const changed=()=>{dirty=true;};
async function handle(message){
 const{id,operation,value}=message;
 try{
  if(operation==='load'){
   runtime=createModRuntime({request,changed});
   const url=URL.createObjectURL(new Blob([value.source],{type:'text/javascript'}));
   try{const module=await import(url);if(typeof module.register!=='function')throw Error('Export register(on) from the UI Mod module');await runtime.load(module.register,value.plugin,value.snapshot);}finally{URL.revokeObjectURL(url);}
  }else if(operation==='update')await runtime.update(value);
  else if(operation==='interact')await runtime.interact(value);
  else if(operation==='command')await runtime.command(value.command,value.args);
  else if(operation==='close')await runtime.close(value);
  else throw Error('Unknown mod operation');
  // Invalidations raised during a draw settle in one follow-up; a module that
  // invalidates every render is bounded by the outer worker watchdog.
  let output;for(let count=0;count<2;count++){dirty=false;output=await runtime.draw();if(!dirty)break;}
  postMessage({id,output});
 }catch(error){postMessage({id,error:String(error?.stack||error)});}
}
onmessage=({data})=>{
 if(data.operation==='ack'){const entry=pending.get(data.id);if(entry){pending.delete(data.id);data.error?entry.reject(Error(data.error)):entry.resolve(data.value);}return;}
 serial=serial.then(()=>handle(data));
};
