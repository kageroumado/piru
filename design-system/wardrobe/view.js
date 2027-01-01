
/* complete looks, so a set can be put on in one tap */
/* where each piece sits: two pieces with the same seat can never be worn together */
const SEATS = {ribbon:"clip", sprout:"top", beanie:"top", beret:"top", cap:"top", straw:"top", grad:"top", nursecap:"top", witch:"top", tophat:"top", frog:"top", nightcap:"top", santa:"top", party:"top", crown:"top",
  catears:"ears", bunny:"ears", horns:"ears", flowers:"band", headphones:"sides", halo:"above",
  glasses:"eyes", shades:"eyes", heartglasses:"eyes", monocle:"eyes", star:"sticker", heartcheeks:"cheeks",
  scarf:"collar", pearls:"collar", bell:"collar", stethoscope:"collar", bowtie:"tie", tie:"tie",
  angel:"wings", bat:"wings", fairy:"wings", cape:"cape", cattail:"tail", deviltail:"tail",
  notes:"air-notes", sparkles:"air-sparkles", balloon:"air-balloon", butterfly:"air-butterfly"};
/* the pieces everyone earns; the rest of the Diary's track belongs to Club */
/* What each piece belongs to. A piece in no collection is on the Diary's earned track, where pages
   earn it and money never does. `pro` collections come with Piru Pro; `shop` ones are sold whole;
   a `season` is sold whole between its dates and then never again. Dates are the first and last day. */
const COLLECTIONS = [
  {id:"rounds", kind:"pro", pieces:["nursecap","stethoscope","heartglasses"], scene:"library"},
  {id:"nightIn", kind:"pro", pieces:["nightcap","notes","sparkles"], scene:"rain"},
  {id:"dapper", kind:"shop", pieces:["tophat","monocle","tie","cape"]},
  {id:"gardenParty", kind:"shop", pieces:["straw","flowers","butterfly","pearls"], scene:"garden"},
  {id:"party", kind:"shop", pieces:["party","balloon","beret"]},
  {id:"spring2027", kind:"season", pieces:["bunny","frog","fairy"], icon:"mint", opens:"2027-03-01", closes:"2027-05-31"},
  {id:"summer2027", kind:"season", pieces:["shades"], icon:"sky", opens:"2027-06-01", closes:"2027-08-31"},
  {id:"autumn2027", kind:"season", pieces:["witch","bat","horns","deviltail"], icon:"honey", opens:"2027-09-01", closes:"2027-11-30"},
  {id:"winter2027", kind:"season", pieces:["santa","bell"], scene:"stars", icon:"berry", opens:"2027-12-01", closes:"2028-02-29"}];
const collectionOf = (id) => (COLLECTIONS.find((c) => c.pieces.includes(id)) || {}).id || null;
/* pairs kept apart by hand: they move, or are flat sprites, so the surface test cannot judge them */
const CLASH = [["balloon","notes"],["balloon","butterfly"]];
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

/* which color and style a piece is worn in */
const pick = (d, opt) => { const o=(opt||{})[d.id]||{}; const ci=Math.max(0,d.colors.findIndex(c=>c[0]===o.c)), s=(d.styles.find(x=>x[0]===o.s)||d.styles[0])[0]; return {c:d.colors[ci][1], ci, s}; };
/* build a dressed pill: ids = the pieces worn, env = {skin, opt} */
function dress(ids, env){ const K=SKINS[env.skin]||SKINS.classic; const pill=buildPill(K); const parts={}, motion=[], soft=[];
  (ids||[]).forEach(id=>{ const d=P[id]; if(!d || parts[id]) return; const g=new T.Group(); g.name=d.slot+"."+d.id; const k=pick(d,env.opt); d.build(g,K,pill,k.c,k.s); (d.hides||[]).forEach(h=>pill.userData[h].forEach(b=>{ b.visible=false; }));
    const seen=new Set(); g.traverse(o=>{ const m=o.material; if(m && m.color && !m.userData.raw && !seen.has(m)){ seen.add(m); m.color.convertSRGBToLinear(); if(m.emissive) m.emissive.convertSRGBToLinear(); } if(o.userData.flex) soft.push(o); });
    pill.add(g); parts[id]=g; if(g.userData.motion) motion.push(...g.userData.motion); });
  const d={pill, parts, K, motion, soft}; d.pose=(t,w,since)=>{ applyMotion(motion,t,w,since); soft.forEach(bend); }; d.pose(0.4,{calm:1},99); return d; }
/* bounds of what can be seen (confetti waiting inside a hat does not count) */
function boxIn(o){ const box=new T.Box3(), b=new T.Box3(); o.updateMatrixWorld(true); o.traverse(m=>{ if(!m.isMesh || m.userData.confetti) return; const g=m.geometry; g.computeBoundingBox(); b.copy(g.boundingBox).applyMatrix4(m.matrixWorld); box.union(b); }); return box; }

const zed = () => { const q=[[-0.05,0.06],[0.05,0.06],[-0.05,-0.06],[0.05,-0.06]].map(p=>V(p[0],p[1],0)); const pts=[]; for(let i=0;i<3;i++) for(let k=0;k<6;k++) pts.push(q[i].clone().lerp(q[i+1],k/6)); pts.push(q[3]); return new T.CatmullRomCurve3(pts,false,"centripetal"); };
/* the two things that say how Piru is: Zzz when sleepy, a cup of tea when resting */
function buildProps(night){ const same=(...a)=>({calm:a,glad:a,sleepy:a,resting:a}); const F=TAU*0.35;
  const zzz=new T.Group(), zm=mat(night?ok(0.9612, 0.0171, 306.72):ok(0.7843, 0.0524, 308.49),{roughness:0.6}); [0.75,0.85,1.15].forEach((k,i)=>{ const n=node(zzz); add(n,sweepGeo(zed(),{n:40,m:8,rx:()=>0.014}),zm,null,null,k); const o=i/3*TAU; move(zzz,n,"px",same(0,0.35,F,o,"saw")); move(zzz,n,"py",same(0,0.7,F,o,"saw")); move(zzz,n,"vis",same(0,1,F,o,"arch")); move(zzz,n,"rz",same(0,0.15,1.3,i)); });
  const cup=new T.Group(), cm=mat(C.white,{roughness:0.3}); add(cup,turned([[0.07,-0.085],[0.1,-0.08],[0.118,-0.03],[0.13,0.05],[0.132,0.083],[0.122,0.086],[0.114,0.07]],44,{n:30}),cm); add(cup,new T.CylinderGeometry(0.117,0.117,0.01,36),mat(ok(0.8388, 0.0578, 64.05),{roughness:0.3}),[0,0.062,0]);
  add(cup,new T.TorusGeometry(0.052,0.016,10,28),cm,[0.143,0,0]); add(cup,turned([[0,-0.1],[0.13,-0.1],[0.19,-0.085],[0.205,-0.07],[0.19,-0.072],[0.12,-0.084],[0,-0.084]],44,{n:30}),mat(ok(0.8718, 0.0798, 351.5))); 
  const sm=mat(night?ok(0.9612, 0.0171, 306.72):ok(1, 0, 0),{transparent:true,opacity:0.7}); [-0.04,0.045].forEach((x,i)=>{ const n=node(cup,[x,0.12+i*0.02,0]); add(n,sweepGeo(path([[0,0,0],[0.022,0.05,0],[-0.018,0.1,0],[0.012,0.16,0]]),{n:20,m:8,rx:prof([0,0.006],[0.5,0.013],[1,0.004])}),sm); move(cup,n,"py",same(0,0.03,1.3,i*2)); move(cup,n,"sx",same(0,0.4,1.7,i*2)); });
  /* a low desk with an open book, a mug and a pencil, for keeping someone company while they work */
  const desk=new T.Group(), wood=mat(ok(0.9301, 0.0297, 70.98),{roughness:0.7}), page=mat(ok(0.9974, 0.003, 89.13),{roughness:0.9}), cover=mat(ok(0.8114, 0.1077, 351.59),{roughness:0.6});
  const plank=new T.Shape(), w=0.98, h=0.3, r=0.09; plank.moveTo(-w+r,-h); plank.lineTo(w-r,-h); plank.quadraticCurveTo(w,-h,w,-h+r); plank.lineTo(w,h-r); plank.quadraticCurveTo(w,h,w-r,h); plank.lineTo(-w+r,h); plank.quadraticCurveTo(-w,h,-w,h-r); plank.lineTo(-w,-h+r); plank.quadraticCurveTo(-w,-h,-w+r,-h); add(desk,extr(plank,0.035,0.012,3),wood,[0,0,0],[PI/2,0,0]);
  [-1,1].forEach(s=>[-1,1].forEach(k=>add(desk,turned([[0.022,-0.34],[0.03,-0.3],[0.036,-0.02]],20,{n:8}),wood,[s*0.84,0,k*0.2])));
  const book=node(desk,[-0.12,0.035,0.02],[0,0.12,0]); [-1,1].forEach(s=>{ slab(book,(u,v)=>V(s*u*0.27,0.012+0.045*Math.sin(Math.min(1,u*1.25)*PI)*(1-u*0.35),(v-0.5)*0.36),14,4,0.016,page,page,{flip:s<0}); slab(book,(u,v)=>V(s*u*0.285,-0.004,(v-0.5)*0.385),4,2,0.01,cover,cover,{flip:s<0});
    [0,1,2,3].forEach(i=>add(book,new T.BoxGeometry(0.17-0.03*(i===3),0.002,0.007),mat(ok(0.9282, 0.0129, 338.31)),[s*0.14,0.066-0.004*i*0,-0.09+i*0.055],[0,0,-s*0.03])); });
  /* the page she is on lifts now and then */ const leaf=node(book,[0,0.03,0]); slab(leaf,(u,v)=>V(u*0.25,0.02*Math.sin(u*PI),(v-0.5)*0.34),12,3,0.004,page,page); move(desk,leaf,"rz",{calm:[0.16,1.2,0.42,0,"flick"],glad:[0.16,1.6,0.9,0,"flick"],sleepy:[0.12],resting:[0.14]});
  const mug=node(desk,[0.56,0.105,0.02]); add(mug,turned([[0.055,-0.07],[0.072,-0.066],[0.078,0],[0.08,0.07],[0.073,0.073],[0.068,0.06]],36,{n:24}),mat(ok(0.874, 0.0579, 301.97),{roughness:0.35})); add(mug,new T.CylinderGeometry(0.07,0.07,0.008,30),mat(ok(0.7586, 0.0562, 60.11),{roughness:0.3}),[0,0.052,0]); add(mug,new T.TorusGeometry(0.036,0.011,10,24),mat(ok(0.874, 0.0579, 301.97),{roughness:0.35}),[0.094,0,0]);
  const pc=node(desk,[-0.62,0.036,0.1],[0,0.7,PI/2]); add(pc,new T.CylinderGeometry(0.013,0.013,0.22,6),mat(ok(0.9162, 0.1264, 93.97))); add(pc,new T.ConeGeometry(0.013,0.035,6),mat(ok(0.9605, 0.0232, 77.35)),[0,0.127,0]); add(pc,new T.CylinderGeometry(0.013,0.013,0.022,6),mat(ok(0.8151, 0.1031, 355.32)),[0,-0.12,0]);
  return {zzz,cup,desk}; }
