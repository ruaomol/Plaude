// The native registry owns discovery, availability and grouping. This module
// resolves its stable IDs without manufacturing a catalogue or capabilities.
export function catalogSections(entries=[],discovery={}) {
 const byID=new Map(entries.map(entry=>[entry.id,entry]));
 const sections=(discovery.groups||[]).map(group=>({...group,items:(group.entryIDs||[]).map(id=>byID.get(id)).filter(Boolean)})).filter(group=>group.items.length);
 const assigned=new Set(sections.flatMap(group=>group.items.map(entry=>entry.id)));
 const remaining=entries.filter(entry=>!assigned.has(entry.id));
 return [...sections,...(remaining.length?[{id:'native-remaining',title:'',items:remaining}]:[])];
}
export function catalogBanners(entries=[],discovery={}) {
 const byID=new Map(entries.map(entry=>[entry.id,entry]));
 return (discovery.banners||[]).map(banner=>({...banner,items:(banner.entryIDs||[]).map(id=>byID.get(id)).filter(Boolean)})).filter(banner=>banner.items.length&&banner.title);
}
export function catalogIconURL(value) {
 if(typeof value!=='string')return null;
 return /^data:image\/(?:png|jpeg|webp);(?:base64,|charset=utf-8,)/i.test(value)||/^plaude-chat:\/\/reference\//.test(value)||/^plaude-chat:\/\/integration-icon\/[a-f0-9]{64}$/.test(value)?value:null;
}
export function initialFormValues(form) {
 return Object.fromEntries((form?.fields||[]).map(field=>[field.name,field.secret||field.type==='secret'?'':String(field.value??form.values?.[field.name]??'')]));
}
export function formSubmission(entryID,form,values) {
 const fields=form?.fields||[];
 const missing=fields.filter(field=>field.required&&!field.configured&&!String(values[field.name]??'').trim());
 if(missing.length)return {missing:missing.map(field=>field.label||field.name)};
 return {payload:{name:entryID,formID:form.id,revision:form.revision,values:Object.fromEntries(fields.map(field=>[field.name,String(values[field.name]??'')]))}};
}
const statusLabels={configured:'已配置',disabled:'已停用',needs_auth:'需要登录',auth_required:'需要登录',available:'可添加',enabled:'已启用',not_enabled:'未启用',connected:'已连接',error:'连接失败',installed:'已添加',needs_configuration:'需要配置',requires_env:'需要配置',missing_dependencies:'缺少依赖',unavailable:'暂不可用'};
const metadataLabels={name:'名称',id:'标识',transport:'连接方式',type:'类型',url:'服务地址',args:'参数',command:'启动命令',env:'环境变量',requiredenv:'所需配置',auth:'认证方式',authtype:'认证方式',source:'来源',provider:'发布者',version:'版本',category:'分类',tier:'级别',path:'安装位置',capabilities:'能力',dependencies:'依赖',repository:'源码仓库',revision:'固定版本',platforms:'适用平台',knownissues:'已知问题',installurl:'安装来源',installref:'固定版本',bootstrap:'安装步骤',granted:'已授权',requirements:'依赖',toolsets:'工具集',commands:'命令',hooks:'钩子',enabled:'启用状态',status:'状态',description:'说明'};
const nativeLabels={official:'Pi',community:'社区',experimental:'实验',optional:'可选',standard:'标准',recommended:'推荐',advanced:'高级',builtin:'内置',essential:'基础',stdio:'本机进程',http:'HTTP',sse:'SSE',oauth:'OAuth',none:'无'};
const normalize=name=>String(name||'').replace(/[\s_-]/g,'').toLowerCase();
export const integrationStatusLabel=status=>statusLabels[status]||status||'';
export const integrationMetadataLabel=name=>metadataLabels[normalize(name)]||name||'';
const categoryLabels={stdio:'本机连接器',http:'HTTP',sse:'SSE',streamable_http:'HTTP',general:'通用'};
export const integrationCategoryLabel=category=>categoryLabels[category]||category||'';
export function formatIntegrationValue(value,name='',translate=text=>text) {
 if(value===undefined||value===null)return '—';
 if(typeof value==='boolean')return translate(value?'是':'否');
 if(Array.isArray(value))return value.length?value.map(item=>formatIntegrationValue(item,name,translate)).join('\n'):'—';
 if(typeof value==='object')return Object.entries(value).map(([key,item])=>translate(integrationMetadataLabel(key))+': '+formatIntegrationValue(item,key,translate)).join('\n')||'—';
 const key=normalize(name);
 if(key==='status')return translate(integrationStatusLabel(String(value)));
 if(['source','tier','category','transport','authtype','auth'].includes(key))return translate(nativeLabels[value]||String(value));
 return String(value);
}
