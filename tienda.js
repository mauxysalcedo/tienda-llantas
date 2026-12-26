/* ===== DATOS DE LA TIENDA: lo que está vacío sale en la página como espacio marcado ===== */
const TIENDA={nombre:'Colombia Tires',ciudad:'',whatsapp:'+1 (732) 874-4332',correo:'',garantiaDias:null};

/* true = muestra con medidas de ejemplo, sin base de datos */
const MUESTRA=false;

/* Conexión a la base de datos. Esta clave es pública: solo permite ver medidas y crear pedidos. */
const BASE={url:'https://opjbhnvhewwufcoqxzzf.supabase.co',clave:'sb_publishable_eMTGTriErKoysx-RAHmtig_3pkAWB9T'};

async function api(ruta,{metodo='GET',datos,token,cabeceras={}}={}){
 const r=await fetch(BASE.url+ruta,{method:metodo,headers:{apikey:BASE.clave,...(token?{Authorization:'Bearer '+token}:{}),...(datos?{'Content-Type':'application/json'}:{}),...cabeceras},body:datos?JSON.stringify(datos):undefined,signal:AbortSignal.timeout(15000)});
 const texto=await r.text(),j=texto?JSON.parse(texto):null;
 if(!r.ok)throw Object.assign(new Error(j?.message||j?.msg||j?.error_description||'error'),{estado:r.status,codigo:j?.error_code||j?.code,detalle:j?.details});
 return j;
}
const nombreMedida=x=>`${x.ancho}/${x.perfil} R${x.rin}`;
