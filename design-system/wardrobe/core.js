(function(){
"use strict";
const T = Geom;
/* a color from Oklch (L 0..1, C, h in degrees), as Display P3 components under P3's transfer curve (the sRGB one).
   A color P3 cannot show keeps its lightness and hue and gives up chroma until it fits, as design-system/color/colorimetry.py's fit_chroma does. */
const ok = (L, C, h) => { const p3 = c => { const a=c*Math.cos(h*Math.PI/180), b=c*Math.sin(h*Math.PI/180);
    const l=(L+0.3963377922*a+0.2158037581*b)**3, m=(L-0.1055613423*a-0.0638541748*b)**3, s=(L-0.0894841821*a-1.2914855379*b)**3;
    return [3.1281105290*l-2.2570750184*m+0.1293047884*s, -1.0911281609*l+2.4132667618*m-0.3221681709*s, -0.0260136497*l-0.5080276490*m+1.5333166822*s]; };
  const fits = v => v.every(x => x>=-1e-4 && x<=1+1e-4); let v=p3(C);
  if(!fits(v)){ let lo=0, hi=C; for(let i=0;i<48;i++){ const mid=(lo+hi)/2; if(fits(p3(mid))) lo=mid; else hi=mid; } v=p3(lo); }
  const enc=x=>{ x=Math.min(1,Math.max(0,x)); return x<=0.0031308 ? 12.92*x : 1.055*x**(1/2.4)-0.055; };
  return new T.Color().setRGB(enc(v[0]), enc(v[1]), enc(v[2])); };
const C = {pink:ok(0.7666, 0.1542, 357.26), pinkDeep:ok(0.6822, 0.1828, 359.65), cream:ok(0.9788, 0.0118, 51.32), ink:ok(0.2881, 0.043, 344.24), blush:ok(0.7524, 0.1598, 2.38), white:ok(1, 0, 0),
  teal:ok(0.6043, 0.0926, 216.31), berry:ok(0.6068, 0.193, 1.61), plum:ok(0.4374, 0.1236, 297.87), navy:ok(0.2941, 0.059, 287.76), soot:ok(0.3349, 0.0564, 297.66), gold:ok(0.843, 0.1195, 82.4), rose:ok(0.6869, 0.1789, 3.31), leaf:ok(0.7696, 0.117, 149.25), edge:ok(0.8093, 0.0376, 323.1)};
const R = 0.5, HALF = 0.45, SEAM = 0.06, PI = Math.PI, TAU = Math.PI*2;
const mat = (color, o={}) => new T.MeshStandardMaterial(Object.assign({color, roughness:0.42, metalness:0}, o));
const flat = (color, o={}) => mat(color, Object.assign({roughness:0.55, flatShading:true}, o));
const metal = (color, o={}) => mat(color, Object.assign({roughness:0.3, metalness:0.2}, o));
const basic = (color, o={}) => new T.MeshBasicMaterial(Object.assign({color}, o));
const skinMat = (color, o) => { const m=mat(color,o); m.userData.raw=true; return m; };
const glass = (color, opacity) => new T.MeshStandardMaterial({color, transparent:true, opacity, roughness:0.05, depthWrite:false, side:T.DoubleSide});
const V = (x,y,z) => new T.Vector3(x,y,z);
const clamp = (x,a,b) => Math.min(b,Math.max(a,x));
/* radius of the pill's surface at height y */
const pillR = y => Math.abs(y)<=HALF ? R : Math.sqrt(Math.max(0, R*R-(Math.abs(y)-HALF)**2));
/* signed distance from a point to the pill's surface (negative = inside) */
const pillSdf = p => { const dy=Math.max(Math.abs(p.y)-HALF,0); return Math.sqrt(p.x*p.x+dy*dy+p.z*p.z)-R; };
const pillNormal = p => { const n=V(p.x, Math.abs(p.y)>HALF ? p.y-Math.sign(p.y)*HALF : 0, p.z); return n.lengthSq()<1e-9 ? V(0,1,0) : n.normalize(); };
const add = (parent, geo, material, pos, rot, scl) => { const m=new T.Mesh(geo,material); if(pos) m.position.set(pos[0],pos[1],pos[2]); if(rot) m.rotation.set(rot[0],rot[1],rot[2]);
  if(scl!==undefined && scl!==null){ if(typeof scl==="number") m.scale.setScalar(scl); else m.scale.set(scl[0],scl[1],scl[2]); } parent.add(m); return m; };
const node = (parent, pos, rot) => { const g=new T.Group(); if(pos) g.position.set(pos[0],pos[1],pos[2]); if(rot) g.rotation.set(rot[0],rot[1],rot[2]); parent.add(g); return g; };

/* ---------- shared state ---------- */
const SLOTS = ["head","face","neck","back","tail","extra"];
/* a skin recolors the capsule only; accessories keep their own colors, except the few whose first color is "Match Piru" */
const SKINS = {
  classic:  {top:ok(0.8718, 0.0798, 351.5), bot:ok(0.9905, 0.0051, 51.2), seam:ok(0.8114, 0.1077, 351.59), heart:ok(1, 0, 0), outline:ok(0.8935, 0.0418, 348.26), line:ok(0.5455, 0.0452, 340.96)},
  coral:    {top:ok(0.8792, 0.0661, 38.35), bot:ok(0.9919, 0.0067, 77.57), seam:ok(0.8232, 0.0814, 36.53), heart:ok(1, 0, 0), outline:ok(0.9125, 0.0351, 37.16), line:ok(0.5371, 0.0443, 295.59)},
  mint:     {top:ok(0.9045, 0.0553, 172.08), bot:ok(0.9963, 0.0054, 158.53), seam:ok(0.8409, 0.0743, 174.25), heart:ok(1, 0, 0), outline:ok(0.93, 0.0306, 171.36), line:ok(0.6057, 0.0403, 181.06)},
  lilac:    {top:ok(0.8912, 0.0544, 303.74), bot:ok(0.9918, 0.0051, 307.45), seam:ok(0.8354, 0.0681, 302.35), heart:ok(1, 0, 0), outline:ok(0.9261, 0.0307, 303.39), line:ok(0.565, 0.0573, 301.23)},
  sky:      {top:ok(0.9043, 0.0449, 234.34), bot:ok(0.9936, 0.0035, 241.98), seam:ok(0.8425, 0.061, 232.95), heart:ok(1, 0, 0), outline:ok(0.9337, 0.0242, 236.28), line:ok(0.5769, 0.0417, 251.26)},
  honey:    {top:ok(0.9285, 0.0804, 86.62), bot:ok(0.9937, 0.0068, 86.87), seam:ok(0.8736, 0.1031, 86.53), heart:ok(1, 0, 0), outline:ok(0.9373, 0.0447, 84.73), line:ok(0.5609, 0.0379, 67.52)},
  berry:    {top:ok(0.7504, 0.1327, 351.28), bot:ok(0.9858, 0.0077, 353.66), seam:ok(0.67, 0.1431, 349.72), heart:ok(1, 0, 0), outline:ok(0.8877, 0.0475, 351.63), line:ok(0.529, 0.0557, 344.11)},
  midnight: {top:ok(0.6974, 0.0829, 295.15), bot:ok(0.9677, 0.0119, 298.04), seam:ok(0.6134, 0.0824, 294.6), heart:ok(1, 0, 0), outline:ok(0.8859, 0.0379, 297.44), line:ok(0.505, 0.0609, 298.45)}};

/* ---------- smooth shapes ---------- */
/* a smooth value along 0..1 through [u,value] pairs, without overshoot (monotone cubic) */
function prof(...k){ const n=k.length, d=[], m=[]; for(let i=0;i<n-1;i++) d.push((k[i+1][1]-k[i][1])/(k[i+1][0]-k[i][0]));
  for(let i=0;i<n;i++){ if(i===0) m.push(d[0]); else if(i===n-1) m.push(d[n-2]); else m.push(d[i-1]*d[i]<=0?0:2*d[i-1]*d[i]/(d[i-1]+d[i])); }
  return u=>{ if(u<=k[0][0]) return k[0][1]; if(u>=k[n-1][0]) return k[n-1][1]; let i=0; while(u>k[i+1][0]) i++; const h=k[i+1][0]-k[i][0], x=(u-k[i][0])/h, a=x*x, b=a*x;
    return (2*b-3*a+1)*k[i][1]+(b-2*a+x)*h*m[i]+(3*a-2*b)*k[i+1][1]+(b-a)*h*m[i+1]; }; }
const path = pts => { const c=new T.CatmullRomCurve3(pts.map(p=>V(p[0],p[1],p[2]||0)),false,"centripetal"); c.arcLengthDivisions=240; return c; };
/* one normal per position, so seams and closed ends shade as one surface */
const SN = new WeakMap();
function smoothAttr(geo){ if(SN.has(geo)) return SN.get(geo); const p=geo.attributes.position, n=geo.attributes.normal; const acc=new Map();
  const key=i=>Math.round(p.getX(i)*4000)+","+Math.round(p.getY(i)*4000)+","+Math.round(p.getZ(i)*4000);
  for(let i=0;i<p.count;i++){ const k=key(i); let a=acc.get(k); if(!a){ a=[0,0,0]; acc.set(k,a); } a[0]+=n.getX(i); a[1]+=n.getY(i); a[2]+=n.getZ(i); }
  const out=new Float32Array(p.count*3); for(let i=0;i<p.count;i++){ const a=acc.get(key(i)); const l=Math.hypot(a[0],a[1],a[2])||1; out[i*3]=a[0]/l; out[i*3+1]=a[1]/l; out[i*3+2]=a[2]/l; }
  const at=new T.BufferAttribute(out,3); SN.set(geo,at); return at; }
function weld(geo){ geo.computeVertexNormals(); SN.delete(geo); const s=smoothAttr(geo); geo.setAttribute("normal", new T.BufferAttribute(s.array.slice(),3)); geo.userData.welded=true; return geo; }
/* a soft tube along a curve: rx across, ry toward the viewer, e squares the section off (1 = oval), rounded ends (roundEnd: as round as it is wide, for flat things) */
function sweepGeo(curve, o){ const n=o.n||36, m=o.m||20, u0=o.u0||0, u1=o.u1===undefined?1:o.u1, e=o.e||1, rx=o.rx, ry=o.ry||o.rx, F=o.F||V(0,0,1), sh=o.shift||(()=>0);
  const fr=[]; let N=null, prev=null; const N0=n; // frames run over the whole curve, so bands of one curve line up
  const at=u=>{ const x=clamp(u,0,1)*N0, i=Math.min(N0-1,Math.floor(x)), f=x-i, a=fr[i], b=fr[i+1]; return {p:curve.getPointAt(clamp(u,0,1)), t:curve.getTangentAt(clamp(u,0,1)), N:a.N.clone().lerp(b.N,f).normalize()}; };
  for(let i=0;i<=N0;i++){ const t=curve.getTangentAt(i/N0); if(!N) N=F.clone(); else N.applyQuaternion(new T.Quaternion().setFromUnitVectors(prev,t)); N.addScaledVector(t,-N.dot(t)).normalize(); prev=t.clone(); fr.push({N:N.clone()}); }
  const rings=[]; const k=Math.max(2,Math.round(n*(u1-u0)));
  const capR=o.capK===undefined?1:o.capK;
  if(o.cap0!==false) for(let i=0;i<5;i++){ const a=(1-i/5)*PI/2; rings.push([u0,Math.cos(a),-Math.sin(a)*capR]); }
  for(let i=0;i<=k;i++) rings.push([u0+(u1-u0)*i/k,1,0]);
  if(o.cap1!==false) for(let i=1;i<=5;i++){ const a=i/5*PI/2; rings.push([u1,Math.cos(a),Math.sin(a)*capR]); }
  const pos=[], us=[], idx=[]; rings.forEach(([u,s,d])=>{ const f=at(u), X=f.t.clone().cross(f.N), a=rx(u), b=ry(u), c=f.p.clone().addScaledVector(f.t,d*(o.roundEnd?a:Math.min(a,b))).addScaledVector(f.N,sh(u));
    for(let j=0;j<=m;j++){ const th=j/m*TAU, cs=Math.cos(th), sn=Math.sin(th); const w=o.wob?1+o.wob(u,th):1; const px=Math.sign(cs)*Math.pow(Math.abs(cs),e)*a*s*w, py=Math.sign(sn)*Math.pow(Math.abs(sn),e)*b*s*w;
      pos.push(c.x+X.x*px+f.N.x*py, c.y+X.y*px+f.N.y*py, c.z+X.z*px+f.N.z*py); us.push(u); } });
  for(let i=0;i<rings.length-1;i++) for(let j=0;j<m;j++){ const a=i*(m+1)+j, b=a+1, c=a+m+1, d=c+1; idx.push(a,c,b, b,c,d); }
  const g=new T.BufferGeometry(); g.setAttribute("position",new T.Float32BufferAttribute(pos,3)); g.setIndex(idx); g.userData.us=us; return weld(g); }
/* a sheet with thickness from fn(u,v); matB is the underside. loop = u closes on itself */
function sheetGeo(fn, nu, nv, th, o){ o=o||{}; const P=[], N=[]; const e=1e-3; const W=nv+1;
  for(let i=0;i<=nu;i++) for(let j=0;j<=nv;j++){ const u=i/nu, v=j/nv; const p=fn(u,v); const du=fn(o.loop?u+e:Math.min(1,u+e),v).sub(fn(o.loop?u-e:Math.max(0,u-e),v)), dv=fn(u,Math.min(1,v+e)).sub(fn(u,Math.max(0,v-e)));
    const n=du.cross(dv); if(n.lengthSq()<1e-16) n.set(0,0,1); n.normalize(); if(o.flip) n.negate(); P.push(p); N.push(n); }
  const top=[], bot=[]; const T0=i=>P[i].clone().addScaledVector(N[i],th/2), B0=i=>P[i].clone().addScaledVector(N[i],-th/2); const push=(a,p)=>a.push(p.x,p.y,p.z);
  const mk=(pos,idx,us)=>{ const g=new T.BufferGeometry(); g.setAttribute("position",new T.Float32BufferAttribute(pos,3)); g.setIndex(idx); g.userData.us=us; return g; };
  const us=[], ti=[], bi=[]; for(let i=0;i<=nu;i++) for(let j=0;j<=nv;j++){ push(top,T0(i*W+j)); push(bot,B0(i*W+j)); us.push(o.usV?j/nv:i/nu); }
  for(let i=0;i<nu;i++) for(let j=0;j<nv;j++){ const a=i*W+j, b=a+1, c=a+W, d=c+1; const q=o.flip?[a,b,c, b,d,c]:[a,c,b, b,c,d]; ti.push(...q); bi.push(...[q[0],q[2],q[1],q[3],q[5],q[4]]); }
  const tu=us.slice(); /* side walls, each triangle turned to face away from the sheet's middle */
  const wall=(list,inner)=>{ const s=top.length/3; list.forEach(i=>{ push(top,T0(i)); push(top,B0(i)); tu.push(us[i],us[i]); });
    for(let k=0;k<list.length-1;k++){ const a=s+k*2, q=T0(list[k]), n=B0(list[k]).sub(q).cross(T0(list[k+1]).sub(q)); const out=P[list[k]].clone().sub(P[inner[k]]).add(P[list[k+1]]).sub(P[inner[k+1]]);
      if(n.dot(out)>=0) ti.push(a,a+1,a+2, a+1,a+3,a+2); else ti.push(a,a+2,a+1, a+1,a+2,a+3); } };
  const row=j=>Array.from({length:nu+1},(_,i)=>i*W+j), col=i=>Array.from({length:nv+1},(_,j)=>i*W+j);
  wall(row(0),row(1)); wall(row(nv),row(nv-1)); if(!o.loop){ wall(col(0),col(1)); wall(col(nu),col(nu-1)); }
  const a=mk(top,ti,tu), b=mk(bot,bi,us); if(o.loop){ a.computeVertexNormals(); b.computeVertexNormals(); seam(a,nu,W); seam(b,nu,W); } else { a.computeVertexNormals(); b.computeVertexNormals(); } return {top:a, bottom:b}; }
function seam(g,nu,W){ const n=g.attributes.normal; for(let j=0;j<W;j++){ const a=j, b=nu*W+j; const x=n.getX(a)+n.getX(b), y=n.getY(a)+n.getY(b), z=n.getZ(a)+n.getZ(b), l=Math.hypot(x,y,z)||1; n.setXYZ(a,x/l,y/l,z/l); n.setXYZ(b,x/l,y/l,z/l); } }
/* cut every edge longer than most in half until none is: a flat cut-out needs points inside it before it can bend */
function finer(geo, most){ const g=geo.index?geo.toNonIndexed():geo; const P=g.attributes.position.array, N=g.attributes.normal.array; let T3=[]; for(let i=0;i<P.length;i+=9) T3.push([0,3,6].map(k=>[P[i+k],P[i+k+1],P[i+k+2],N[i+k],N[i+k+1],N[i+k+2]]));
  const mid=(a,b)=>a.map((v,i)=>(v+b[i])/2), long=(a,b)=>Math.hypot(a[0]-b[0],a[1]-b[1],a[2]-b[2])>most;
  for(let pass=0;pass<8;pass++){ const out=[]; let cut=false; for(const [a,b,c] of T3){ const e=[long(a,b),long(b,c),long(c,a)], n=e.filter(Boolean).length; if(!n){ out.push([a,b,c]); continue; } cut=true; const ab=mid(a,b), bc=mid(b,c), ca=mid(c,a);
      if(n===3) out.push([a,ab,ca],[ab,b,bc],[ca,bc,c],[ab,bc,ca]); else if(n===1){ if(e[0]) out.push([a,ab,c],[ab,b,c]); else if(e[1]) out.push([a,b,bc],[a,bc,c]); else out.push([a,b,ca],[ca,b,c]); }
      else if(!e[0]) out.push([a,b,bc],[a,bc,ca],[ca,bc,c]); else if(!e[1]) out.push([b,c,ca],[b,ca,ab],[ab,ca,a]); else out.push([c,a,ab],[c,ab,bc],[bc,ab,b]); } T3=out; if(!cut) break; }
  const o=new T.BufferGeometry(); o.setAttribute("position",new T.Float32BufferAttribute(T3.flatMap(t=>t.flatMap(v=>v.slice(0,3))),3)); o.setAttribute("normal",new T.Float32BufferAttribute(T3.flatMap(t=>t.flatMap(v=>v.slice(3))),3)); return o; }
/* a profile spun round, with [radius,height] points smoothed into one line */
function turned(pts, seg, o){ o=o||{}; const c=new T.CatmullRomCurve3(pts.map(p=>V(p[0],p[1],0)),false,"centripetal"); const q=o.sharp?pts.map(p=>V(p[0],p[1],0)):c.getSpacedPoints(o.n||36);
  return new T.LatheGeometry(q.map(p=>new T.Vector2(Math.max(0.0001,p.x),p.y)), seg||56); }
/* move every vertex along its own direction from the axis or centre: soft fluff, knit ribs, waves */
function ripple(geo, f){ const p=geo.attributes.position, v=V(0,0,0); for(let i=0;i<p.count;i++){ v.fromBufferAttribute(p,i); f(v); p.setXYZ(i,v.x,v.y,v.z); } return weld(geo); }
const fluffRing = (r, tube, k) => ripple(new T.TorusGeometry(r,tube,16,144), v=>{ const a=Math.atan2(v.y,v.x), c=V(Math.cos(a)*r,Math.sin(a)*r,0), d=v.clone().sub(c), b=Math.atan2(d.z,d.x*Math.cos(a)+d.y*Math.sin(a)); d.multiplyScalar(1+(k||0.1)*(Math.sin(a*17+b*2)+0.7*Math.sin(a*11-b*3+1.3))); v.copy(c.add(d)); });
const fluffBall = r => ripple(new T.SphereGeometry(r,40,28), v=>{ const n=v.clone().normalize(); v.multiplyScalar(1+0.022*(Math.sin(n.x*15+n.y*6)+Math.sin(n.y*14-n.z*7)+Math.sin(n.z*15+n.x*6))); });
/* keep a piece off the pill: any vertex nearer than gap moves straight out to it */
function settle(root, group, gap){ root.updateMatrixWorld(true); const v=V(0,0,0), inv=new T.Matrix4();
  group.traverse(o=>{ if(!o.isMesh) return; const p=o.geometry.attributes.position; inv.copy(o.matrixWorld).invert(); let hit=false;
    for(let i=0;i<p.count;i++){ v.fromBufferAttribute(p,i).applyMatrix4(o.matrixWorld); const d=pillSdf(v); if(d<gap){ v.addScaledVector(pillNormal(v),gap-d); v.applyMatrix4(inv); p.setXYZ(i,v.x,v.y,v.z); hit=true; } }
    if(hit){ if(o.geometry.userData.welded) weld(o.geometry); else o.geometry.computeVertexNormals(); } }); }

/* ---------- soft parts: a chain of joints along a curve bends the mesh ---------- */
function rig(parent, curve, n){ const J=[], at=[]; let up=parent, last=V(0,0,0); for(let i=0;i<n;i++){ const p=curve.getPointAt(i/n); const g=new T.Group(); g.position.copy(p).sub(last); up.add(g); J.push(g); at.push(p); up=g; last=p; } return {J, at, n, parent, end:curve.getPointAt(1)}; }
/* fix something to the free end of a chain */
const onTip = (r, o, p) => { const last=r.at[r.n-1]; o.position.copy(p||r.end).sub(last); r.J[r.n-1].add(o); return o; };
function flex(parent, geo, material, r){ const m=new T.Mesh(geo,material); m.frustumCulled=false; m.userData.flex={r, ready:false}; parent.add(m); return m; }
function bindFlex(m){ const f=m.userData.flex, g=m.geometry, us=g.userData.us, n=f.r.n; f.pos=g.attributes.position.array.slice(); f.nor=g.attributes.normal.array.slice(); f.i0=new Uint8Array(us.length); f.w=new Float32Array(us.length);
  us.forEach((u,i)=>{ const x=clamp(u*n-0.5,0,n-1); const a=Math.min(n-1,Math.floor(x)); let k=x-a; k=k*k*(3-2*k); f.i0[i]=a; f.w[i]=a>=n-1?0:k; }); f.ready=true; }
const _m=[]; const _v=new T.Vector3(), _a=new T.Vector3(), _b=new T.Vector3();
function bend(m){ const f=m.userData.flex; if(!f.ready) bindFlex(m); const r=f.r; for(let i=0;i<r.n;i++){ const j=r.J[i]; j.updateMatrix(); if(!_m[i]) _m[i]=[new T.Matrix4(),new T.Matrix4()]; const M=_m[i]; if(i) M[0].multiplyMatrices(_m[i-1][0],j.matrix); else M[0].copy(j.matrix); M[1].copy(M[0]).multiply(new T.Matrix4().makeTranslation(-r.at[i].x,-r.at[i].y,-r.at[i].z)); }
  const g=m.geometry, P=g.attributes.position, N=g.attributes.normal, sn=g.attributes.sn; if(sn && !f.sn) f.sn=sn.array.slice();
  const dir=(src,at,i,a,b,w)=>{ _v.fromArray(src,i*3); _a.copy(_v).transformDirection(_m[a][1]); if(w>0){ _b.copy(_v).transformDirection(_m[b][1]); _a.lerp(_b,w).normalize(); } at.setXYZ(i,_a.x,_a.y,_a.z); };
  for(let i=0;i<P.count;i++){ const a=f.i0[i], b=a+1, w=f.w[i]; _v.fromArray(f.pos,i*3); _a.copy(_v).applyMatrix4(_m[a][1]); if(w>0){ _b.copy(_v).applyMatrix4(_m[b][1]); _a.lerp(_b,w); } P.setXYZ(i,_a.x,_a.y,_a.z); dir(f.nor,N,i,a,b,w); if(sn) dir(f.sn,sn,i,a,b,w); }
  P.needsUpdate=true; N.needsUpdate=true; if(sn) sn.needsUpdate=true; g.boundingSphere=null; g.boundingBox=null; }

/* ---------- motion: every piece says how it moves in each mood and what it does when Piru reacts ----------
   A line is [node, property, {mood:[pose, swing, speed, offset, wave]}, reaction [kind, size, seconds, turns, delay]].
   Moods left out move like calm. The app reads the same lines, so the prototype and the app move alike. */
const MOODS = ["calm","glad","sleepy","resting"];
const WAVES = {sin:x=>Math.sin(x), flick:x=>{ const u=((x/TAU)%1+1)%1; return u<0.06?Math.sin(u/0.06*PI):(u>0.09&&u<0.15?Math.sin((u-0.09)/0.06*PI):0); }, saw:x=>((x/TAU)%1+1)%1, arch:x=>Math.sin(PI*(((x/TAU)%1+1)%1)), turn:x=>x};
const REACTS = {kick:(u)=>Math.sin(PI*u), shake:(u,n)=>Math.sin(TAU*n*u)*(1-u), fly:u=>u, fall:u=>u*u, show:u=>Math.min(1,u*12,(1-u)*5), spin:u=>1-Math.pow(1-u,3), flap:(u,n)=>Math.pow(Math.sin(PI*n*u),2)*(1-u*0.6), drop:u=>u<0.3?Math.sin(u/0.3*PI/2):1-Math.pow((u-0.3)/0.7,2)};
const move = (g, n, prop, moods, react) => { (g.userData.motion=g.userData.motion||[]).push({n, prop, moods, react}); };
function applyMotion(list, t, w, since){ for(const l of list){ const n=l.n; if(!l.rest) l.rest={rx:n.rotation.x,ry:n.rotation.y,rz:n.rotation.z,px:n.position.x,py:n.position.y,pz:n.position.z,s:n.scale.clone()}; if(l.first===undefined){ l.first=!list.some(k=>k!==l && k.n===n && k.prop===l.prop && k.first); }
    let v=0; for(const m of MOODS){ if(!w[m]) continue; const a=l.moods[m]||l.moods.calm; if(!a) continue; v+=w[m]*((a[0]||0)+(a[1]?a[1]*WAVES[a[4]||"sin"](t*(a[2]||1)+(a[3]||0)):0)); }
    if(l.react){ const [k,size,d,turns,delay]=l.react; const u=(since-(delay||0))/(d||0.9); if(u>0&&u<1) v+=size*REACTS[k](u,turns||1); }
    const b=l.rest; const p=l.prop; if(p==="s"||p==="vis"||p==="sy"||p==="sx"){ if(l.first){ n.scale.copy(b.s); } if(p==="s") n.scale.multiplyScalar(1+v); else if(p==="vis") n.scale.multiplyScalar(Math.max(0.0001,v)); else if(p==="sy") n.scale.y*=1+v; else n.scale.x*=1+v; }
    else { const o=p[0]==="r"?n.rotation:n.position, ax=p[1]; o[ax]=(l.first?b[p]:o[ax])+v; } } }

/* ---------- geometry helpers ---------- */
function halfLathe(top){
  const pts = [];
  if (top){ pts.push(new T.Vector2(R, SEAM)); pts.push(new T.Vector2(R, HALF));
    for (let i=1;i<=16;i++){ const a=i/16*PI/2; pts.push(new T.Vector2(Math.max(0.0001,R*Math.cos(a)), HALF+R*Math.sin(a))); } }
  else { for (let i=16;i>=1;i--){ const a=i/16*PI/2; pts.push(new T.Vector2(Math.max(0.0001,R*Math.cos(a)), -HALF-R*Math.sin(a))); }
    pts.push(new T.Vector2(R, -HALF)); pts.push(new T.Vector2(R, SEAM)); }
  return new T.LatheGeometry(pts, 64);
}
/* heart outline, centered, about 0.32 wide at scale 1 */
function heartPath(sc){ const s=new T.Shape(); const X=x=>x*sc, Y=y=>(y-0.015)*sc;
  s.moveTo(X(0),Y(-0.12)); s.bezierCurveTo(X(-0.03),Y(-0.09),X(-0.16),Y(-0.02),X(-0.16),Y(0.05));
  s.bezierCurveTo(X(-0.16),Y(0.12),X(-0.1),Y(0.15),X(-0.06),Y(0.15)); s.bezierCurveTo(X(-0.02),Y(0.15),X(0),Y(0.12),X(0),Y(0.09));
  s.bezierCurveTo(X(0),Y(0.12),X(0.02),Y(0.15),X(0.06),Y(0.15)); s.bezierCurveTo(X(0.1),Y(0.15),X(0.16),Y(0.12),X(0.16),Y(0.05));
  s.bezierCurveTo(X(0.16),Y(-0.02),X(0.03),Y(-0.09),X(0),Y(-0.12)); return s; }
const HEART = (()=>{ const g = new T.ExtrudeGeometry(heartPath(1),{depth:0.035,bevelEnabled:true,bevelThickness:0.012,bevelSize:0.012,bevelSegments:3,curveSegments:24}); g.center(); return g; })();
/* place something on the pill's front (cylinder part): x across, y up, off = how far it stands off the surface */
function onFront(m, x, y, off){ const z=Math.sqrt(Math.max(0,R*R-x*x)); m.position.set(x*(1+off/R), y, z+off); m.rotation.y=Math.asin(x/R); return m; }
/* hats live in "dome space": origin at the centre of the top dome, so a tilt keeps them hugging the dome */
function dome(g, tiltZ, tiltX){ return node(g,[0,HALF,0],[tiltX||0,0,tiltZ||0]); }
const dR = yd => Math.sqrt(Math.max(0,R*R-yd*yd));

/* ---------- the pill ---------- */
function buildPill(K){
  const root = new T.Group(); const body = new T.Group(); root.add(body);
  const top = new T.Mesh(halfLathe(true), mat(K.top,{roughness:0.32}));
  const bot = new T.Mesh(halfLathe(false), mat(K.bot,{roughness:0.36}));
  const seam = new T.Mesh(new T.TorusGeometry(R+0.0005,0.0045,6,96), mat(K.seam,{roughness:0.5})); seam.rotation.x=PI/2; seam.position.y=SEAM;
  body.add(top,bot,seam);
  const face = {open:[],happy:[],sleepy:[],mouth:null}; const holder = new T.Group(); root.add(holder);
  const arcEye = up => { const m=new T.Mesh(new T.TorusGeometry(0.055,0.017,8,24,PI), mat(K.line,{roughness:0.3})); if(!up) m.rotation.z=PI; return m; };
  const dotEye = () => { const m=new T.Mesh(new T.SphereGeometry(0.066,24,16), mat(K.line,{roughness:0.2})); m.scale.set(1,1.22,0.45);
    const h=new T.Mesh(new T.SphereGeometry(0.022,12,8), mat(C.white,{emissive:ok(1, 0, 0),emissiveIntensity:0.6})); h.position.set(0.022,0.03,0.05); m.add(h); return m; };
  const eO=[dotEye(),dotEye()], eH=[arcEye(true),arcEye(true)], eS=[arcEye(false),arcEye(false)];
  [-1,1].forEach((s,i)=>{ [eO[i],eH[i],eS[i]].forEach(e=>{ onFront(e, s*0.17, -0.16, 0.012); holder.add(e); }); });
  face.open.push(...eO); face.happy.push(...eH); face.sleepy.push(...eS);
  const mouth = new T.Mesh(new T.TorusGeometry(0.045,0.014,8,20,PI), mat(K.line)); onFront(mouth,0,-0.29,0.012); mouth.rotation.z = PI; holder.add(mouth);
  const blush = [-1,1].map(s=>{ const b=new T.Mesh(new T.SphereGeometry(0.07,16,12), mat(ok(0.8615, 0.0834, 356.13),{transparent:true,opacity:0.65})); b.scale.set(1.35,0.8,0.3); onFront(b, s*0.3, -0.3, 0.005); holder.add(b); return b; });
  const h = new T.Mesh(HEART, mat(K.heart,{roughness:0.3})); onFront(h,0,0.3,0.01); holder.add(h);
  root.traverse(o=>{ o.userData.pill = true; });
  root.userData.face = face; root.userData.blush = blush;
  return root;
}
