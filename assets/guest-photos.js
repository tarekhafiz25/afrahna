/* Afrahna guest photo album — shared client (anon key only; RLS + RPC enforce privacy) */
(function(){
"use strict";
var SB_URL="https://sftpjwvxuoptxffsnaez.supabase.co";
var SB_ANON="eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InNmdHBqd3Z4dW9wdHhmZnNuYWV6Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTcxMzk4MjYsImV4cCI6MjExMjcxNTgyNn0.R4-Tp4yJwYOTZOWMAVpOzaj2F6yARtZtEWe3Vb2kes4";
var MAX_ORIGINAL=12*1024*1024, MAX_UPLOAD=5*1024*1024, MAX_DIM=1920;
function headers(extra){var h={apikey:SB_ANON,Authorization:"Bearer "+SB_ANON};if(extra)for(var k in extra)h[k]=extra[k];return h;}
function uuid(){if(crypto.randomUUID)return crypto.randomUUID();var b=new Uint8Array(16);crypto.getRandomValues(b);b[6]=(b[6]&15)|64;b[8]=(b[8]&63)|128;var s="";b.forEach(function(x,i){s+=("0"+x.toString(16)).slice(-2);if([3,5,7,9].indexOf(i)>=0)s+="-";});return s;}
function compress(file){
  return new Promise(function(resolve,reject){
    if(!/^image\/(jpeg|png|webp)$/.test(file.type))return reject(new Error("الصورة لازم تكون JPG أو PNG أو WebP"));
    if(file.size>MAX_ORIGINAL)return reject(new Error("الصورة كبيرة أوي (الحد 12 ميجا)"));
    var img=new Image(),url=URL.createObjectURL(file);
    img.onload=function(){
      var scale=Math.min(1,MAX_DIM/Math.max(img.naturalWidth,img.naturalHeight));
      var c=document.createElement("canvas");
      c.width=Math.max(1,Math.round(img.naturalWidth*scale));
      c.height=Math.max(1,Math.round(img.naturalHeight*scale));
      c.getContext("2d").drawImage(img,0,0,c.width,c.height);
      URL.revokeObjectURL(url);
      c.toBlob(function(blob){
        if(!blob)return reject(new Error("تعذّر تجهيز الصورة"));
        if(blob.size>MAX_UPLOAD)return reject(new Error("الصورة بعد الضغط لسه كبيرة"));
        resolve(blob);
      },"image/jpeg",0.82);
    };
    img.onerror=function(){URL.revokeObjectURL(url);reject(new Error("تعذّر قراءة الصورة"));};
    img.src=url;
  });
}
async function rpc(name,args){
  var r=await fetch(SB_URL+"/rest/v1/rpc/"+name,{method:"POST",headers:headers({"Content-Type":"application/json"}),body:JSON.stringify(args)});
  var t=await r.text(),data=null;try{data=JSON.parse(t);}catch(e){}
  if(!r.ok)throw new Error((data&&data.message)||("HTTP "+r.status));
  return data;
}
async function uploadPhoto(slug,file,guestName,message){
  var blob=await compress(file);
  var path=slug+"/"+uuid()+".jpg";
  var r=await fetch(SB_URL+"/storage/v1/object/guest-photos/"+path,{
    method:"POST",headers:headers({"Content-Type":"image/jpeg","x-upsert":"false"}),body:blob});
  if(!r.ok)throw new Error("تعذّر رفع الصورة (HTTP "+r.status+") — ممكن الألبوم يكون قفل");
  var id=await rpc("register_guest_photo",{p_slug:slug,p_path:path,p_guest_name:guestName||"",p_message:message||"",p_size:blob.size});
  return {id:id,path:path,size:blob.size};
}
async function fetchPhotoBlob(path){
  var r=await fetch(SB_URL+"/storage/v1/object/guest-photos/"+path,{headers:headers()});
  if(!r.ok)throw new Error("تعذّر تحميل الصورة (HTTP "+r.status+")");
  return r.blob();
}
/* store-only ZIP (photos are already compressed) */
var CRC_TABLE=null;
function crc32(bytes){
  if(!CRC_TABLE){CRC_TABLE=[];for(var n=0;n<256;n++){var c=n;for(var k=0;k<8;k++)c=c&1?0xEDB88320^(c>>>1):c>>>1;CRC_TABLE[n]=c>>>0;}}
  var crc=0xFFFFFFFF;
  for(var i=0;i<bytes.length;i++)crc=CRC_TABLE[(crc^bytes[i])&255]^(crc>>>8);
  return (crc^0xFFFFFFFF)>>>0;
}
function makeZip(files){ /* files: [{name, bytes:Uint8Array}] */
  var enc=new TextEncoder(),chunks=[],central=[],offset=0;
  files.forEach(function(f){
    var name=enc.encode(f.name),crc=crc32(f.bytes),size=f.bytes.length;
    var local=new DataView(new ArrayBuffer(30));
    local.setUint32(0,0x04034b50,true);local.setUint16(4,20,true);local.setUint16(6,0x0800,true);
    local.setUint32(14,crc,true);local.setUint32(18,size,true);local.setUint32(22,size,true);
    local.setUint16(26,name.length,true);
    chunks.push(new Uint8Array(local.buffer),name,f.bytes);
    var cen=new DataView(new ArrayBuffer(46));
    cen.setUint32(0,0x02014b50,true);cen.setUint16(4,20,true);cen.setUint16(6,20,true);
    cen.setUint16(8,0x0800,true);cen.setUint32(16,crc,true);cen.setUint32(20,size,true);
    cen.setUint32(24,size,true);cen.setUint16(28,name.length,true);cen.setUint32(42,offset,true);
    central.push(new Uint8Array(cen.buffer),name);
    offset+=30+name.length+size;
  });
  var centralSize=central.reduce(function(s,c){return s+c.length;},0);
  var end=new DataView(new ArrayBuffer(22));
  end.setUint32(0,0x06054b50,true);end.setUint16(8,files.length,true);end.setUint16(10,files.length,true);
  end.setUint32(12,centralSize,true);end.setUint32(16,offset,true);
  return new Blob(chunks.concat(central,[new Uint8Array(end.buffer)]),{type:"application/zip"});
}
/* Normalize a WhatsApp number to +<country><number>, or "" if invalid.
   Egyptian local 01xxxxxxxxx -> +201xxxxxxxxx. Explicit consent is enforced
   by callers and again server-side: no consent, no stored number. */
function normalizePhone(raw){
  var s=String(raw||"").replace(/[٠-٩]/g,function(d){return "٠١٢٣٤٥٦٧٨٩".indexOf(d);})
    .replace(/[۰-۹]/g,function(d){return "۰۱۲۳۴۵۶۷۸۹".indexOf(d);})
    .replace(/[\s\-().]/g,"");
  if(!s)return "";
  if(s.indexOf("00")===0)s="+"+s.slice(2);
  if(/^01[0125]\d{8}$/.test(s))s="+20"+s.slice(1);
  else if(/^1[0125]\d{8}$/.test(s))s="+20"+s;
  else if(/^\d+$/.test(s))s="+"+s;
  return /^\+[1-9]\d{7,14}$/.test(s)?s:"";
}
function guestToken(slug){
  var k="afrahna_rsvp_token_"+slug,t=null;
  try{t=localStorage.getItem(k);}catch(e){}
  if(!t){t=uuid()+uuid();try{localStorage.setItem(k,t);}catch(e){}}
  return t;
}
window.AfrahnaGuestPhotos={
  uploadPhoto:uploadPhoto,fetchPhotoBlob:fetchPhotoBlob,makeZip:makeZip,crc32:crc32,
  albumInfo:function(slug){return rpc("guest_album_info",{p_slug:slug});},
  listPhotos:function(slug,secret){return rpc("list_guest_photos",{p_slug:slug,p_secret:secret});},
  moderate:function(slug,secret,id,status){return rpc("moderate_guest_photo",{p_slug:slug,p_secret:secret,p_photo:id,p_status:status});},
  normalizePhone:normalizePhone,
  submitRsvp:function(slug,name,attending,companions,phone,consent){
    var ok=!!consent, num=ok?normalizePhone(phone):"";
    return rpc("submit_rsvp",{p_slug:slug,p_guest_token:guestToken(slug),p_guest_name:name,p_attending:!!attending,p_companions:attending?companions:0,p_whatsapp_phone:num||null,p_photo_reminder_consent:!!(ok&&num)});
  },
  listRsvp:function(slug,secret){return rpc("list_rsvp_guests",{p_slug:slug,p_secret:secret});},
  deleteRsvp:function(slug,secret,id){return rpc("delete_rsvp_guest",{p_slug:slug,p_secret:secret,p_guest:id});},
  markReminderSent:function(slug,secret,id){return rpc("mark_rsvp_reminder_sent",{p_slug:slug,p_secret:secret,p_guest:id});}
};
})();
