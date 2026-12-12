// The worker controls only its value. Identity and receipt routing are owned by
// the signed host page and must never be replaced by a worker message.
export function modStoreRequest(owner,requestID,input){
 if(!input||typeof input!=='object'||Array.isArray(input)||Object.keys(input).some(key=>!['key','value','remove'].includes(key)))throw Error('Unsupported UI Mod store field');
 if(typeof input.key!=='string'||!input.key||new TextEncoder().encode(input.key).length>128)throw Error('Invalid UI Mod store key');
 if(input.remove!==undefined&&typeof input.remove!=='boolean')throw Error('Invalid UI Mod store operation');
 return{key:input.key,value:input.value,remove:input.remove===true,modID:owner.id,revision:owner.revision,requestID};
}
