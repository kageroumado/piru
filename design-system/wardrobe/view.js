
/* complete looks, so a set can be put on in one tap */
/* where each piece sits: two pieces with the same seat can never be worn together */
const SEATS = {ribbon:"clip", sprout:"top", beanie:"top", beret:"top", cap:"top", straw:"top", grad:"top", nursecap:"top", witch:"top", tophat:"top", frog:"top", nightcap:"top", santa:"top", party:"top", crown:"top",
  catears:"ears", bunny:"ears", horns:"ears", flowers:"band", headphones:"sides", halo:"above",
  glasses:"eyes", shades:"eyes", heartglasses:"eyes", monocle:"eyes", star:"sticker", heartcheeks:"cheeks",
  scarf:"collar", pearls:"collar", bell:"collar", stethoscope:"collar", bowtie:"tie", tie:"tie",
  angel:"wings", bat:"wings", fairy:"wings", cape:"cape", cattail:"tail", deviltail:"tail",
  notes:"air-notes", sparkles:"air-sparkles", balloon:"air-balloon", butterfly:"air-butterfly"};
/* the pieces everyone earns; the rest of the Diary's track belongs to Club */
const FREE = ["ribbon","glasses","bowtie","sprout","beanie","star","scarf","catears","heartcheeks","cap","cattail","headphones","grad","angel","crown"];
/* pairs kept apart by hand: they move, or are flat sprites, so the surface test cannot judge them */
const CLASH = [["balloon","notes"],["balloon","butterfly"],["notes","headphones"]].slice(0,2);
const P = {}; SLOTS.forEach(s=>Object.values(W[s]).forEach(d=>{ d.seat=SEATS[d.id]; P[d.id]=d; }));
/* complete looks, so a set can be put on in one tap */
const LOOKS = [
  ["Nurse",["nursecap","heartcheeks","stethoscope","angel"]],
  ["Kitty",["catears","ribbon","bell","cattail"]],
  ["Little devil",["horns","bowtie","bat","deviltail"],{bowtie:"Black"}],
  ["Angel",["halo","pearls","angel","sparkles"]],
  ["Scholar",["grad","glasses","tie"]],
  ["Dapper",["tophat","monocle","bowtie"]],
  ["Witch",["witch","cape","cattail","sparkles"]],
  ["Garden",["flowers","fairy","butterfly","star"]],
  ["Winter",["beanie","scarf","heartcheeks"]],
  ["Music",["headphones","shades","notes"]],
  ["Party",["party","heartglasses","bowtie","balloon","sparkles"]]];

/* ---------- outline for flat backgrounds: every solid mesh gets an inverted hull pushed out along smoothed normals ---------- */
function outlineify(group, color, width){ const list=[]; group.traverse(o=>{ if(o.isMesh && !o.userData.noOutline && !o.material.transparent && o.geometry.attributes.normal) list.push(o); });
  list.forEach(o=>{ const geo=o.geometry; if(!geo.attributes.sn) geo.setAttribute("sn",smoothAttr(geo));
    const sc=Math.cbrt(Math.abs(o.matrixWorld.determinant()))||1; const w=width/sc;
    const m=new T.MeshBasicMaterial({color, side:T.BackSide});
    m.onBeforeCompile=sh=>{ sh.uniforms.ow={value:w}; sh.vertexShader="attribute vec3 sn;\nuniform float ow;\n"+sh.vertexShader.replace("#include <begin_vertex>","vec3 transformed = position + normalize(sn)*ow;"); };
    m.customProgramCacheKey=()=>"piru-outline";
    const h=new T.Mesh(geo,m); h.userData.noOutline=true; h.userData.hull=true; o.add(h); }); }

/* which color and style a piece is worn in */
const pick = (d, opt) => { const o=(opt||{})[d.id]||{}; const ci=Math.max(0,d.colors.findIndex(c=>c[0]===o.c)), s=(d.styles.find(x=>x[0]===o.s)||d.styles[0])[0]; return {c:d.colors[ci][1], ci, s}; };
/* build a dressed pill: ids = the pieces worn, env = {skin, backdrop, opt} */
function dress(ids, env){ const K=SKINS[env.skin]||SKINS.classic; const pill=buildPill(K, env.backdrop); const parts={}, motion=[], soft=[];
  (ids||[]).forEach(id=>{ const d=P[id]; if(!d || parts[id]) return; const g=new T.Group(); g.name=d.slot+"."+d.id; const k=pick(d,env.opt); d.build(g,K,pill,k.c,k.s); (d.hides||[]).forEach(h=>pill.userData[h].forEach(b=>{ b.visible=false; }));
    const seen=new Set(); g.traverse(o=>{ const m=o.material; if(m && m.color && !m.userData.raw && !seen.has(m)){ seen.add(m); m.color.convertSRGBToLinear(); if(m.emissive) m.emissive.convertSRGBToLinear(); } if(o.userData.flex) soft.push(o); });
    pill.add(g); parts[id]=g; if(g.userData.motion) motion.push(...g.userData.motion); });
  if (env.backdrop==="white"){ pill.updateMatrixWorld(true); Object.values(parts).forEach(g=>outlineify(g, K.outline, 0.016)); }
  if (env.backdrop==="night"){ pill.updateMatrixWorld(true); Object.values(parts).forEach(g=>outlineify(g, ok(0.5648, 0.0953, 295.03), 0.011)); }   // dark pieces need an edge on a dark background
  const d={pill, parts, K, motion, soft}; d.pose=(t,w,since)=>{ applyMotion(motion,t,w,since); soft.forEach(bend); }; d.pose(0.4,{calm:1},99); return d; }
/* bounds of what can be seen (confetti waiting inside a hat does not count) */
function boxIn(o){ const box=new T.Box3(), b=new T.Box3(); o.updateMatrixWorld(true); o.traverse(m=>{ if(!m.isMesh || m.userData.hull || m.userData.confetti) return; const g=m.geometry; g.computeBoundingBox(); b.copy(g.boundingBox).applyMatrix4(m.matrixWorld); box.union(b); }); return box; }
function boxOf(d){ d.pill.updateMatrixWorld(true); const box=boxIn(d.pill);
  Object.values(d.parts).forEach(g=>{ const b=g.userData.bounds; if(b){ box.min.x=Math.min(box.min.x,b[0]); box.min.y=Math.min(box.min.y,b[1]); box.max.x=Math.max(box.max.x,b[2]); box.max.y=Math.max(box.max.y,b[3]); } }); return box; }

/* ---------- a view (renderer + scene) ---------- */
function lights(scene){ const hemi=new T.HemisphereLight(ok(0.9768, 0.0129, 353.13),ok(0.6749, 0.0428, 337.96),0.62); const key=new T.DirectionalLight(ok(1, 0, 0),0.95); key.position.set(2.5,4,5);
  const rim=new T.DirectionalLight(ok(0.9052, 0.0564, 352.83),0.45); rim.position.set(-4,2,-3); scene.add(hemi,key,rim); return {hemi,key,rim}; }
function makeView(canvas, opts){
  const renderer = new T.WebGLRenderer({canvas, antialias:true, alpha:false});
  renderer.setPixelRatio(Math.min(2, window.devicePixelRatio||1)); renderer.outputEncoding = T.sRGBEncoding;
  const scene = new T.Scene(); const camera = new T.PerspectiveCamera(opts.fov||34, 1, 0.1, 100); const L = lights(scene);
  const v = {renderer,scene,camera,canvas,hemi:L.hemi,key:L.key,opts,holder:null,pill:null,props:{},dragYaw:0,hop:0,since:99,w:{calm:1,glad:0,sleepy:0,resting:0},mood:"calm",last:"",box:null};
  new ResizeObserver(()=>{ const w=canvas.clientWidth, h=canvas.clientHeight; if(!w||!h) return; renderer.setSize(w,h,false); camera.aspect=w/h; camera.updateProjectionMatrix(); if(v.box) frame(v); }).observe(canvas);
  return v;
}
/* fit the camera to whatever the pill is wearing, with headroom for the hop */
function frame(v){ const box=v.box; const top=Math.max(1.05,box.max.y)+0.38, bot=-1.3; const halfV=(top-bot)/2, cy=(top+bot)/2;
  const tanV=Math.tan(v.camera.fov*Math.PI/360), asp=v.camera.aspect||1.5; let dist=halfV/tanV;
  const xmin=Math.min(-0.62,box.min.x)-0.12, xmax=Math.max(0.62,box.max.x)+0.12;
  if (v.opts.phone){ // the pill sits left of the speech bubble
    dist=Math.max(dist, Math.max(-xmin/0.57, xmax/1.43)/(tanV*asp), 4.9); const hw=dist*tanV*asp;
    v.camera.position.set(0.43*hw, cy+0.05, dist); v.camera.lookAt(0.43*hw, cy, 0);
  } else { dist=Math.max(dist, Math.max(-xmin,xmax)/(tanV*asp), 5.8); v.camera.position.set(0, cy+0.05, dist); v.camera.lookAt(0, cy, 0); } }
const keyOf = () => S.worn.slice().sort().map(id=>id+JSON.stringify(S.opt[id]||"")).join("|")+S.time+S.backdrop+S.skin;
function scrap(root){ root.traverse(o=>{ if(o.isMesh||o.isSprite){ if(o.geometry && o.geometry!==HEART) o.geometry.dispose(); if(o.material){ if(o.material.map && o.material.map!==SHADOW_TEX) o.material.map.dispose(); o.material.dispose(); } } }); }
const zed = () => { const c=new T.CurvePath(); const q=[[-0.05,0.06],[0.05,0.06],[-0.05,-0.06],[0.05,-0.06]].map(p=>V(p[0],p[1],0)); const pts=[]; for(let i=0;i<3;i++) for(let k=0;k<6;k++) pts.push(q[i].clone().lerp(q[i+1],k/6)); pts.push(q[3]); return new T.CatmullRomCurve3(pts,false,"centripetal"); };
/* the two things that say how Piru is: Zzz when sleepy, a cup of tea when resting */
function buildProps(night){ const same=(...a)=>({calm:a,glad:a,sleepy:a,resting:a}); const F=TAU*0.35;
  const zzz=new T.Group(), zm=mat(night?ok(0.9149, 0.0372, 306.4):ok(0.5887, 0.0874, 306.37),{roughness:0.6}); [0.75,0.85,1.15].forEach((k,i)=>{ const n=node(zzz); add(n,sweepGeo(zed(),{n:40,m:8,rx:()=>0.014}),zm,null,null,k); const o=i/3*TAU; move(zzz,n,"px",same(0,0.35,F,o,"saw")); move(zzz,n,"py",same(0,0.7,F,o,"saw")); move(zzz,n,"vis",same(0,1,F,o,"arch")); move(zzz,n,"rz",same(0,0.15,1.3,i)); });
  const cup=new T.Group(), cm=mat(C.white,{roughness:0.3}); add(cup,turned([[0.07,-0.085],[0.1,-0.08],[0.118,-0.03],[0.13,0.05],[0.132,0.083],[0.122,0.086],[0.114,0.07]],44,{n:30}),cm); add(cup,new T.CylinderGeometry(0.117,0.117,0.01,36),mat(ok(0.6887, 0.097, 56.3),{roughness:0.3}),[0,0.062,0]);
  add(cup,new T.TorusGeometry(0.052,0.016,10,28),cm,[0.143,0,0]); add(cup,turned([[0,-0.1],[0.13,-0.1],[0.19,-0.085],[0.205,-0.07],[0.19,-0.072],[0.12,-0.084],[0,-0.084]],44,{n:30}),mat(C.pink)); 
  const sm=mat(night?ok(0.9149, 0.0372, 306.4):ok(1, 0, 0),{transparent:true,opacity:0.7}); [-0.04,0.045].forEach((x,i)=>{ const n=node(cup,[x,0.12+i*0.02,0]); add(n,sweepGeo(path([[0,0,0],[0.022,0.05,0],[-0.018,0.1,0],[0.012,0.16,0]]),{n:20,m:8,rx:prof([0,0.006],[0.5,0.013],[1,0.004])}),sm); move(cup,n,"py",same(0,0.03,1.3,i*2)); move(cup,n,"sx",same(0,0.4,1.7,i*2)); });
  /* a low desk with an open book, a mug and a pencil, for keeping someone company while they work */
  const desk=new T.Group(), wood=mat(ok(0.8524, 0.0588, 67.74),{roughness:0.7}), page=mat(ok(0.9942, 0.0069, 88.64),{roughness:0.9}), cover=mat(C.pinkDeep,{roughness:0.6});
  const plank=new T.Shape(), w=0.98, h=0.3, r=0.09; plank.moveTo(-w+r,-h); plank.lineTo(w-r,-h); plank.quadraticCurveTo(w,-h,w,-h+r); plank.lineTo(w,h-r); plank.quadraticCurveTo(w,h,w-r,h); plank.lineTo(-w+r,h); plank.quadraticCurveTo(-w,h,-w,h-r); plank.lineTo(-w,-h+r); plank.quadraticCurveTo(-w,-h,-w+r,-h); add(desk,extr(plank,0.035,0.012,3),wood,[0,0,0],[PI/2,0,0]);
  [-1,1].forEach(s=>[-1,1].forEach(k=>add(desk,turned([[0.022,-0.34],[0.03,-0.3],[0.036,-0.02]],20,{n:8}),wood,[s*0.84,0,k*0.2])));
  const book=node(desk,[-0.12,0.035,0.02],[0,0.12,0]); [-1,1].forEach(s=>{ slab(book,(u,v)=>V(s*u*0.27,0.012+0.045*Math.sin(Math.min(1,u*1.25)*PI)*(1-u*0.35),(v-0.5)*0.36),14,4,0.016,page,page,{flip:s<0}); slab(book,(u,v)=>V(s*u*0.285,-0.004,(v-0.5)*0.385),4,2,0.01,cover,cover,{flip:s<0});
    [0,1,2,3].forEach(i=>add(book,new T.BoxGeometry(0.17-0.03*(i===3),0.002,0.007),mat(ok(0.8458, 0.0266, 339.46)),[s*0.14,0.066-0.004*i*0,-0.09+i*0.055],[0,0,-s*0.03])); });
  /* the page she is on lifts now and then */ const leaf=node(book,[0,0.03,0]); slab(leaf,(u,v)=>V(u*0.25,0.02*Math.sin(u*PI),(v-0.5)*0.34),12,3,0.004,page,page); move(desk,leaf,"rz",{calm:[0.16,1.2,0.42,0,"flick"],glad:[0.16,1.6,0.9,0,"flick"],sleepy:[0.12],resting:[0.14]});
  const mug=node(desk,[0.56,0.105,0.02]); add(mug,turned([[0.055,-0.07],[0.072,-0.066],[0.078,0],[0.08,0.07],[0.073,0.073],[0.068,0.06]],36,{n:24}),mat(ok(0.746, 0.1148, 299.32),{roughness:0.35})); add(mug,new T.CylinderGeometry(0.07,0.07,0.008,30),mat(ok(0.5561, 0.0833, 52.17),{roughness:0.3}),[0,0.052,0]); add(mug,new T.TorusGeometry(0.036,0.011,10,24),mat(ok(0.746, 0.1148, 299.32),{roughness:0.35}),[0.094,0,0]);
  const pc=node(desk,[-0.62,0.036,0.1],[0,0.7,PI/2]); add(pc,new T.CylinderGeometry(0.013,0.013,0.22,6),mat(ok(0.8474, 0.161, 83.38))); add(pc,new T.ConeGeometry(0.013,0.035,6),mat(ok(0.9145, 0.0481, 75.3)),[0,0.127,0]); add(pc,new T.CylinderGeometry(0.013,0.013,0.022,6),mat(ok(0.6869, 0.1789, 3.31)),[0,-0.12,0]);
  return {zzz,cup,desk}; }
function rebuild(v){
  if (v.holder){ v.scene.remove(v.holder); scrap(v.holder); }
  const holder = new T.Group(); v.holder = holder; v.scene.add(holder);
  const night = S.time==="night";
  v.scene.background = new T.Color(night?ok(0.2303, 0.046, 296.02):(S.backdrop==="white"?ok(1, 0, 0):(v.opts.phone?ok(0.8883, 0.029, 343.63):ok(0.8819, 0.0255, 337.84))));
  v.hemi.intensity = night?0.4:0.62; v.key.intensity = night?0.35:0.95;
  const d = dress(S.worn,{skin:S.skin, backdrop:night?"night":S.backdrop, opt:S.opt}); v.pill=d.pill; v.d=d; holder.add(v.pill);
  v.box = boxOf(d); frame(v);
  const sh=new T.Mesh(new T.PlaneGeometry(1.7,0.7), new T.MeshBasicMaterial({map:SHADOW_TEX,transparent:true,depthWrite:false})); sh.rotation.x=-Math.PI/2; sh.position.y=-1.18; holder.add(sh); v.shadow=sh;
  const props=buildProps(night), zz=props.zzz, cup=props.cup;
  if (!S.worn.some(id=>P[id].slot==="head")) zz.position.set(0.55,0.9,0.2); else if (v.opts.phone) zz.position.set(0.72,0.1,0.3); else zz.position.set(0.86,0.72,0.25);   // on the phone the Zzz stays under the speech bubble
  holder.add(zz,cup); v.props={zz,cup}; cup.position.set(0.95,-0.85,0.35);
  v.last = keyOf();
}
function currentMood(){ if (S.paused) return "resting"; if (S.mood!=="auto") return S.mood; return S.time==="night" ? "sleepy" : "calm"; }
function animate(v, t, dt){
  if (keyOf()!==v.last) rebuild(v);
  const mood = currentMood(); const face = v.pill.userData.face; const glad = mood==="glad" || v.hop>0; const blink = (t % 3.6) < 0.12;
  face.open.forEach(e=>{ e.visible = !glad && mood!=="sleepy"; e.scale.y = blink ? 0.12 : 1.22; });
  face.happy.forEach(e=>{ e.visible = glad; }); face.sleepy.forEach(e=>{ e.visible = !glad && mood==="sleepy"; });
  v.props.zz.visible = mood==="sleepy" && !glad; v.props.cup.visible = mood==="resting";
  ["zz","cup"].forEach(k=>applyMotion(v.props[k].userData.motion, t, v.w, v.since));
  /* moods melt into each other instead of switching; being glad starts a reaction */
  if (mood!==v.mood){ if(mood==="glad") v.since=0; v.mood=mood; } v.since+=dt; const goal=glad||v.since<1.4?"glad":mood; MOODS.forEach(m=>{ v.w[m]+=((m===goal?1:0)-v.w[m])*Math.min(1,dt*(goal==="glad"?9:3.5)); });
  const speed = mood==="sleepy"?0.7:(mood==="resting"?1.0:1.6);
  if (v.hop>0) v.hop = Math.max(0, v.hop - dt);
  const hopY = v.hop>0 ? Math.abs(Math.sin((1-v.hop/0.9)*Math.PI*2))*0.28 : 0;
  const squash = v.hop>0 ? 1 + Math.sin((1-v.hop/0.9)*Math.PI*4)*0.05 : 1;
  if (!v.dragging) v.dragYaw *= 0.96;
  const bob = Math.sin(t*speed)*0.05; const tilt = mood==="sleepy" ? 0.12+Math.sin(t*0.7)*0.03 : Math.sin(t*0.9)*0.04;
  v.pill.position.y = bob + hopY; const k=1-(bob+hopY)*0.8; v.shadow.scale.set(k,k,k); v.shadow.material.opacity=k;
  v.pill.rotation.z = tilt; v.pill.rotation.y = (v.fixedYaw!==undefined ? v.fixedYaw : Math.sin(t*0.5)*0.3) + v.dragYaw; v.pill.scale.set(1/squash, squash, 1/squash);
  v.d.pose(t, v.w, v.since);
  v.renderer.render(v.scene, v.camera);
}

/* ---------- thumbnails and contact sheets: one hidden renderer ---------- */
let SH = null;
function shot(ids, o){ o=o||{};
  if (!SH){ const c=document.createElement("canvas"); const r=new T.WebGLRenderer({canvas:c,antialias:true,alpha:true,preserveDrawingBuffer:true}); r.outputEncoding=T.sRGBEncoding; r.setPixelRatio(1);
    const scene=new T.Scene(); const L=lights(scene); SH={r,scene,cam:new T.PerspectiveCamera(30,1,0.1,100),c,L}; }
  SH.L.hemi.intensity=o.night?0.4:0.62; SH.L.key.intensity=o.night?0.35:0.95;
  const px=(o.size||96)*2; SH.r.setSize(px,px,false);
  const bd=o.backdrop||"mauve"; const d=dress(ids,{skin:o.skin||"classic", backdrop:bd, opt:o.opt}); if(o.pose) d.pose(o.pose[0],{[o.pose[1]]:1},o.pose[2]===undefined?99:o.pose[2]); const holder=new T.Group(); holder.add(d.pill); holder.rotation.y=o.yaw||0; SH.scene.add(holder);
  SH.scene.background = o.bg===undefined ? null : new T.Color(o.bg); SH.r.setClearColor(ok(0, 0, 0),0);
  holder.updateMatrixWorld(true); let cx=0, cy, half;
  const part=o.focus && d.parts[o.focus];
  if (part){ const b=boxIn(part); const bn=part.userData.bounds; if(bn){ b.min.x=Math.min(b.min.x,bn[0]); b.min.y=Math.min(b.min.y,bn[1]); b.max.x=Math.max(b.max.x,bn[2]); b.max.y=Math.max(b.max.y,bn[3]); }
    const c=b.getCenter(new T.Vector3()), s=b.getSize(new T.Vector3()); half=Math.max(0.62, Math.max(s.x,s.y)/2+0.3); cx=c.x*0.75; cy=c.y*0.75; }
  else { const b=boxOf(d); cy=(b.min.y+b.max.y)/2; const rad=Math.max(-b.min.x,b.max.x,-b.min.z,b.max.z); half=Math.max((b.max.y-b.min.y)/2, rad)+0.12; }
  const dist=half/Math.tan(15*Math.PI/180); SH.cam.position.set(cx,cy+0.3,dist); SH.cam.lookAt(cx,cy,0);
  SH.r.render(SH.scene,SH.cam); const url=SH.c.toDataURL("image/png"); SH.scene.remove(holder); scrap(holder); return url; }
const TILE_YAW = {head:0.3, face:0, neck:0, back:2.5, tail:-2.3, extra:0.2};
const TILES = {};
const ALL = SLOTS.flatMap(s=>Object.values(W[s])).sort((a,b)=>a.at-b.at);
