// Classic ES3 Windows Script Host QR matrix adapter. No shell, packages or network.
var fso = new ActiveXObject('Scripting.FileSystemObject');
var sourceFile = __SOURCE__;
var payloadFile = __PAYLOAD__;
var outputFile = __OUTPUT__;
var version = __VERSION__;
function encodeJsonString(t){return '"'+t.replace(/\\/g,'\\\\').replace(/"/g,'\\"').replace(/[\x00-\x1f]/g,function(c){var h=c.charCodeAt(0).toString(16);return '\\u'+'0000'.slice(h.length)+h;})+'"';}
function readUtf8(path){
  var s=new ActiveXObject('ADODB.Stream');s.Type=2;s.Charset='utf-8';s.Open();s.LoadFromFile(path);var t=s.ReadText();s.Close();return t;
}
function writeUtf8(path,text){
  var s=new ActiveXObject('ADODB.Stream');s.Type=2;s.Charset='utf-8';s.Open();s.WriteText(text);s.SaveToFile(path,2);s.Close();
}
var payload=fso.OpenTextFile(payloadFile,1,false).ReadAll();
var originalSource=fso.OpenTextFile(sourceFile,1,false).ReadAll();
var api=new Function(originalSource+';return qrcode;')();
var q=api(version,'L');
q.addData(payload,'Byte');
q.make();
var rows=[];
for(var y=0;y<q.getModuleCount();y++){
  var line=''; for(var x=0;x<q.getModuleCount();x++) line += q.isDark(y,x)?'1':'0'; rows.push(line);
}
var output="[";for(var k=0;k<rows.length;k++){output+=(k?",":"")+encodeJsonString(rows[k]);}writeUtf8(outputFile,output+"]");