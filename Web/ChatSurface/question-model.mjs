const RECOMMENDED_SUFFIX=/\s*(?:\(Recommended\)|（推荐）|\(推荐\))\s*$/i;

export function parseOptionLabel(label=''){
 const text=String(label||'');
 if(!RECOMMENDED_SUFFIX.test(text))return {text,recommended:false};
 const stripped=text.replace(RECOMMENDED_SUFFIX,'').trim();
 return {text:stripped||text,recommended:Boolean(stripped)};
}

function normalizeOptions(raw=[]){
 return (raw||[]).map(option=>typeof option==='string'?{label:option}:option).filter(option=>typeof option?.label==='string');
}

function normalizeField(field={}){
 const options=normalizeOptions(field.options||field.choices);
 const multiSelect=Boolean(field.multiSelect||field.multi_select||field.multiple);
 const isSecret=Boolean(field.isSecret||field.format==='password');
 const multiline=Boolean(field.multiline||field.format==='textarea'||field.format==='multiline');
 const kind=field.kind||field.inputKind||(options.length?(multiSelect?'multi':'single'):isSecret?'secret':field.format==='date'?'date':field.format==='time'?'time':(field.format==='datetime'||field.format==='date-time')?'datetime':multiline?'textarea':'text');
 const allowCustom=typeof field.allowCustom==='boolean'?field.allowCustom:typeof field.isOther==='boolean'?field.isOther:options.length>0;
 return {
  ...field,
  name:String(field.name||field.id||'answer'),
  label:String(field.label||field.title||field.name||''),
  description:typeof field.description==='string'?field.description:'',
  kind,
  required:field.required!==false,
  options,
  multiSelect:kind==='multi'||multiSelect,
  allowCustom,
  isSecret,
  multiline,
  placeholder:typeof field.placeholder==='string'?field.placeholder:'',
  defaultValue:field.defaultValue!==undefined?field.defaultValue:field.default,
  minimum:typeof field.minimum==='number'&&Number.isFinite(field.minimum)?field.minimum:undefined,
  maximum:typeof field.maximum==='number'&&Number.isFinite(field.maximum)?field.maximum:undefined,
  step:typeof field.step==='number'&&Number.isFinite(field.step)&&field.step>0?field.step:(kind==='integer'?1:undefined),
  unit:typeof field.unit==='string'?field.unit:'',
  format:typeof field.format==='string'?field.format:''
 };
}

function mergePendingMeta(base,pending){
 const options=normalizeOptions(base.options||base.choices);
 const live=pending?.message===base.question;
 const mergedOptions=live&&Array.isArray(pending.choices)&&pending.choices.length
  ?pending.choices.map((label,index)=>({...options.find(option=>option.label===label)||options[index]||{},label}))
  :(live&&Array.isArray(pending.choices)?[]:options);
 const multiSelect=live?Boolean(pending.multiple):Boolean(base.multiSelect||base.multi_select||base.multiple);
 const fieldsSource=(live&&Array.isArray(pending.fields)&&pending.fields.length)?pending.fields:(Array.isArray(base.fields)&&base.fields.length?base.fields:null);
 const fields=fieldsSource?fieldsSource.map(normalizeField):undefined;
 const format=(live&&pending.format)||base.format||'';
 const isSecret=Boolean((live&&pending.isSecret)||base.isSecret||format==='password');
 const multiline=Boolean((live&&pending.multiline)||base.multiline||format==='textarea'||format==='multiline');
 const explicitKind=(live&&pending.inputKind)||base.inputKind||base.kind;
 const inputKind=fields?.length?'form':explicitKind||(mergedOptions.length?(multiSelect?'multi':'single'):isSecret?'secret':format==='date'?'date':format==='time'?'time':(format==='datetime'||format==='date-time')?'datetime':multiline?'textarea':'text');
 const allowCustom=live&&typeof pending.allowCustom==='boolean'?pending.allowCustom
  :typeof base.allowCustom==='boolean'?base.allowCustom
  :typeof base.isOther==='boolean'?base.isOther
  :mergedOptions.length>0;
 const pick=(key)=>live&&pending[key]!==undefined&&pending[key]!==null&&pending[key]!==''?pending[key]:base[key];
 const min=pick('minimum'),max=pick('maximum'),step=pick('step');
 return {
  ...base,
  options:mergedOptions,
  multiSelect:inputKind==='multi'||multiSelect,
  inputKind,
  allowCustom,
  isSecret,
  multiline,
  header:typeof base.header==='string'?base.header:(live&&typeof pending.header==='string'?pending.header:''),
  description:typeof pick('description')==='string'?pick('description'):'',
  placeholder:typeof pick('placeholder')==='string'?pick('placeholder'):'',
  defaultValue:live&&pending.default!==undefined?pending.default:(base.defaultValue!==undefined?base.defaultValue:base.default),
  minimum:typeof min==='number'&&Number.isFinite(min)?min:undefined,
  maximum:typeof max==='number'&&Number.isFinite(max)?max:undefined,
  step:typeof step==='number'&&Number.isFinite(step)&&step>0?step:(inputKind==='integer'?1:undefined),
  unit:typeof pick('unit')==='string'?pick('unit'):'',
  format,
  ...(fields?{fields}:{})
 };
}

export function questionInput(input={},pending){
 const questions=(input.questions||[]).filter(q=>q&&typeof q.question==='string').map(q=>mergePendingMeta(q,pending));
 if(pending&&!questions.some(q=>q.question===pending.message)){
  questions.push(mergePendingMeta({question:pending.message,options:(pending.choices||[]).map(label=>({label}))},pending));
 }
 return {questions};
}

export function questionReplies(input,responses){
 return input.questions.map(q=>({question:q.question,answer:responses[q.question]==='[No preference]'?null:responses[q.question]??null}));
}

export function parseNumericValue(raw,kind='number',min,max){
 const text=String(raw??'').trim();
 if(!text)return {valid:false,value:null,error:''};
 const n=Number(text);
 if(!Number.isFinite(n))return {valid:false,value:null,error:'invalid'};
 if(kind==='integer'&&!Number.isInteger(n))return {valid:false,value:null,error:'integer'};
 if(min!==undefined&&n<min)return {valid:false,value:null,error:'min'};
 if(max!==undefined&&n>max)return {valid:false,value:null,error:'max'};
 return {valid:true,value:n,error:''};
}
