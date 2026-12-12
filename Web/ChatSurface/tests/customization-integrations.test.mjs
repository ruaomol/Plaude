import test from 'node:test';
import assert from 'node:assert/strict';
import {catalogSections,catalogBanners,catalogIconURL,initialFormValues,formSubmission,integrationStatusLabel,integrationMetadataLabel,integrationCategoryLabel,formatIntegrationValue} from '../customization-model.mjs';
const entries=[{id:'mcp/native-a',name:'A',installed:false},{id:'plugin/native-b',name:'B',installed:true},{id:'plugin/native-c',name:'C',installed:false}];
test('integration discovery resolves only native IDs and retains ungrouped registry items',()=>{
 const discovery={groups:[{id:'native-group',title:'Native source',entryIDs:['plugin/native-b','unknown']}],banners:[{id:'feature',title:'Actual native feature',entryIDs:['mcp/native-a']},{id:'stale',title:'Stale',entryIDs:['removed']}]};
 assert.deepEqual(catalogSections(entries,discovery).map(group=>[group.id,group.items.map(e=>e.id)]),[['native-group',['plugin/native-b']],['native-remaining',['mcp/native-a','plugin/native-c']]]);
 assert.deepEqual(catalogBanners(entries,discovery).map(banner=>banner.items.map(e=>e.id)),[['mcp/native-a']]);
 assert.deepEqual(catalogBanners(entries,{}),[]);
 assert.deepEqual(catalogSections([],discovery),[]);
});
test('integration icons accept native resources and data, without loading arbitrary remote logos',()=>{
 for(const url of ['https://example.com/logo.svg','javascript:alert(1)','file:///private/config','data:text/html;base64,eA=='])assert.equal(catalogIconURL(url),null);
 for(const url of ['plaude-chat://reference/customization/icon.svg','data:image/png;base64,eA=='])assert.equal(catalogIconURL(url),url);
});
test('native integration icon URLs require one exact 64-digit resource token',()=>{
 const token='0123456789abcdef'.repeat(4),url='plaude-chat://integration-icon/'+token;
 assert.equal(catalogIconURL(url),url);
 for(const invalid of [url+'?scope=other',url+'#fragment',url+'/extra',url+'0',url.slice(0,-1),'plaude-chat://integration-icon/../'+token,'plaude-chat://integration-icon.example/'+token,'plaude-chat://integration-icon/'+token.replace('a','g'),'plaude-chat://integration-icon:99/'+token])assert.equal(catalogIconURL(invalid),null);
});
test('configuration forms never restore a secret from the native snapshot and submit exact form identity',()=>{
 const form={id:'form-a',revision:'rev1',values:{token:'must-not-read',endpoint:'https://example.test'},fields:[{name:'token',label:'Token',secret:true,required:true,configured:true,value:'must-not-read'},{name:'endpoint',label:'Endpoint',type:'text',required:true}]};
 assert.deepEqual(initialFormValues(form),{token:'',endpoint:'https://example.test'});
 const result=formSubmission('native-a',form,{token:'typed-secret',endpoint:'https://example.test',unknown:'ignored'});
 assert.deepEqual(result.payload,{name:'native-a',formID:'form-a',revision:'rev1',values:{token:'typed-secret',endpoint:'https://example.test'}});
 assert.deepEqual(formSubmission('native-a',form,{token:'',endpoint:''}),{missing:['Endpoint']});
 assert.deepEqual(formSubmission('native-a',form,{token:'',endpoint:'configured'}).payload.values,{token:'',endpoint:'configured'});
});

test('native structured settings and status labels stay readable without object coercion',()=>{
 assert.equal(integrationStatusLabel('configured'),'已配置');
 assert.equal(integrationStatusLabel('needs_auth'),'需要登录');
 assert.equal(integrationStatusLabel('unknown_native_state'),'unknown_native_state');
 assert.equal(integrationMetadataLabel('authType'),'认证方式');
 const value=formatIntegrationValue({args:['--port','4000'],capabilities:{enabled:true,name:'native-provider'}});
 assert.equal(value,'参数: --port\n4000\n能力: 启用状态: 是\n名称: native-provider');
 assert.doesNotMatch(value,/\[object Object\]/);
 assert.equal(formatIntegrationValue('stdio','transport'),'本机进程');
 assert.equal(formatIntegrationValue('community','name'),'community');
});

test('known native category labels are readable without rewriting unknown registry metadata',()=>{
 assert.equal(integrationCategoryLabel('stdio'),'本机连接器');
 assert.equal(integrationCategoryLabel('http'),'HTTP');
 assert.equal(integrationCategoryLabel('sse'),'SSE');
 assert.equal(integrationCategoryLabel('general'),'通用');
 assert.equal(integrationCategoryLabel('custom-native-category'),'custom-native-category');
});
