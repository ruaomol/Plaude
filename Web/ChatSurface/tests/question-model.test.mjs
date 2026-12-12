import test from 'node:test';
import assert from 'node:assert/strict';
import {parseNumericValue,parseOptionLabel,questionInput,questionReplies} from '../question-model.mjs';

test('real Pi choices normalize to the reference schema without losing descriptions',()=>{
 const result=questionInput({questions:[{question:'Audience?',choices:[{label:'Team',description:'Internal context'},'Client']},{question:'Sections?',multi_select:true,choices:['Summary','Charts']}]},{message:'Audience?',choices:['Team','Client'],multiple:false});
 assert.deepEqual(result.questions[0].options,[{label:'Team',description:'Internal context'},{label:'Client'}]);
 assert.equal(result.questions[1].multiSelect,true);
 assert.equal(result.questions[0].allowCustom,true);
 assert.equal(result.questions[1].allowCustom,true);
 assert.deepEqual(questionReplies(result,{'Audience?':'Custom audience','Sections?':['Summary','Charts']}),[{question:'Audience?',answer:'Custom audience'},{question:'Sections?',answer:['Summary','Charts']}]);
 assert.deepEqual(questionReplies(result,{'Audience?':'[No preference]'}),[{question:'Audience?',answer:null},{question:'Sections?',answer:null}]);
});

test('recommended suffixes strip cleanly for display badges',()=>{
 assert.deepEqual(parseOptionLabel('PostgreSQL (Recommended)'),{text:'PostgreSQL',recommended:true});
 assert.deepEqual(parseOptionLabel('深色模式（推荐）'),{text:'深色模式',recommended:true});
 assert.deepEqual(parseOptionLabel('SQLite'),{text:'SQLite',recommended:false});
});

test('rich input kinds (text, secret, number, boolean, date, multi-field form) normalize and validate',()=>{
 const form=questionInput({questions:[{question:'Configure deploy'}]},{
  message:'Configure deploy',choices:[],multiple:false,inputKind:'form',
  fields:[
   {name:'host',label:'Host',kind:'text',required:true,placeholder:'api.example.com'},
   {name:'port',label:'Port',kind:'integer',minimum:1,maximum:65535,default:8080},
   {name:'token',label:'API Token',kind:'secret',isSecret:true},
   {name:'tls',label:'Enable TLS',kind:'boolean',default:true},
   {name:'release',label:'Release date',kind:'date',format:'date'},
  ]
 });
 assert.equal(form.questions[0].inputKind,'form');
 assert.equal(form.questions[0].fields.length,5);
 assert.equal(form.questions[0].fields[1].minimum,1);
 assert.equal(form.questions[0].fields[2].isSecret,true);
 assert.deepEqual(questionReplies(form,{'Configure deploy':{host:'api.example.com',port:8080,tls:true}}),
  [{question:'Configure deploy',answer:{host:'api.example.com',port:8080,tls:true}}]);

 const slider=questionInput({questions:[{question:'Timeout'}]},{
  message:'Timeout',choices:[],multiple:false,inputKind:'integer',minimum:5,maximum:120,step:5,unit:'s',default:30
 });
 assert.equal(slider.questions[0].inputKind,'integer');
 assert.equal(slider.questions[0].unit,'s');
 assert.equal(slider.questions[0].defaultValue,30);

 assert.deepEqual(parseNumericValue('42','integer',1,100),{valid:true,value:42,error:''});
 assert.equal(parseNumericValue('42.5','integer',1,100).error,'integer');
 assert.equal(parseNumericValue('0','integer',1,100).error,'min');
 assert.equal(parseNumericValue('150','integer',1,100).error,'max');
 assert.equal(parseNumericValue('abc','number').error,'invalid');
});
