
/* ---------- shared accessory parts ---------- */
const slab = (parent, fn, nu, nv, th, mTop, mBot, o) => { const g=sheetGeo(fn,nu,nv,th,o); return [add(parent,g.top,mTop), add(parent,g.bottom,mBot||mTop)]; };
function crossMesh(w, t, d, m){ const g=new T.Group(); const s=new T.Shape(), a=w/2, b=t/2; [[-b,-a],[b,-a],[b,-b],[a,-b],[a,b],[b,b],[b,a],[-b,a],[-b,b],[-a,b],[-a,-b],[-b,-b]].forEach((p,i)=>i?s.lineTo(p[0],p[1]):s.moveTo(p[0],p[1]));
  const e=new T.ExtrudeGeometry(s,{depth:d,bevelEnabled:true,bevelThickness:0.006,bevelSize:0.006,bevelSegments:2}); e.translate(0,0,-d/2); add(g,e,m); return g; }
/* the bow: each loop is one ribbon that leaves the knot, turns round and comes back behind itself; two notched tails.
   o: size, wrap (loops lean back round the pill), tails (length, 0 = none), tilt */
function bow(parent, c, o){ o=o||{}; const g=node(parent); const L=0.33, D=0.085, wrap=o.wrap||0, out=flat(c.a,{roughness:0.6}), inn=flat(c.b||c.a,{roughness:0.7}), kn=flat(c.k||c.a,{roughness:0.55}); const loops=[];
  const h=prof([0,0.05],[0.25,0.085],[0.6,0.15],[0.85,0.172],[1,0.16]);
  [-1,1].forEach(sd=>{ const lp=node(g,null,[0,sd*wrap,sd*(o.tip===undefined?0.13:o.tip)]); loops.push(lp);
    const fn=(s,v)=>{ const a=s*TAU, k=(1-Math.cos(a))/2, w=(v-0.5)*2, back=s>0.5?Math.sin((s-0.5)*TAU):0; const x=L*Math.pow(k,0.8)*(1-0.13*w*w*k); const z=D*Math.sin(a)*Math.pow(k,0.35)+0.013*Math.cos(w*PI*2.5)*Math.pow(1-k,1.2)*Math.sign(Math.sin(a)||1);
      const y=w*h(k)*(1+0.2*back)+0.02*back; return V(sd*(0.02+x), y, z); };
    slab(lp,fn,18,6,0.016,out,inn,{flip:sd<0}); });
  const tails=[]; if(o.tails!==0) [-1,1].forEach(sd=>{ const T0=o.tails||0.34; const c2=path([[0,0,0],[sd*0.05,-T0*0.35,0.012],[sd*0.12,-T0*0.7,0.0],[sd*0.2,-T0,0.012]]); const tl=node(g,[sd*0.02,-0.02,-0.01]); const r=rig(tl,c2,3);
    const wd=prof([0,0.028],[0.4,0.05],[1,0.066]); const fn=(u,v)=>{ const w=(v-0.5)*2; const uu=u*(1-0.2*(1-Math.abs(w))); const p=c2.getPointAt(uu), t=c2.getTangentAt(uu); const sx=-t.y, sy=t.x; const l=Math.hypot(sx,sy)||1; return V(p.x+sx/l*w*wd(uu), p.y+sy/l*w*wd(uu), p.z+0.008*Math.cos(w*PI)); };
    const s=sheetGeo(fn,8,4,0.014,{flip:false}); tails.push({r, parts:[[s.top,out],[s.bottom,inn]], tl, sd}); });
  add(g,sweepGeo(path([[0,-0.052,0.03],[0,0,0.045],[0,0.052,0.03]]),{n:4,m:10,rx:prof([0,0.045],[0.5,0.056],[1,0.045]),ry:()=>0.05,e:0.75,capK:0.5}),kn);
  g.scale.setScalar(o.size||1); g.userData.loops=loops; g.userData.tails=tails;
  /* once the bow is in place, tails are kept off the pill and then made bendable */
  g.userData.finish=(root,gap)=>{ const tmp=[]; tails.forEach(t=>t.parts.forEach(([geo,m])=>{ const x=add(t.tl,geo,m); x.userData.part=t; tmp.push(x); })); if(gap!==undefined) settle(root,g,gap); tmp.forEach(x=>{ const t=x.userData.part; t.tl.remove(x); flex(t.tl,x.geometry,x.material,t.r); }); };
  return g; }
/* the small bow: two soft, plump loops pinched at a round knot, and two short ends */
function puffBow(parent, c, o){ o=o||{}; const g=node(parent), m=mat(c.a,{roughness:0.6}), k=mat(c.k,{roughness:0.55}); const loops=[];
  const h=prof([0,0.022],[0.3,0.05],[0.7,0.083],[1,0.06]), t=prof([0,0.02],[0.5,0.034],[1,0.026]);
  [-1,1].forEach(sd=>{ const lp=node(g,null,[0,sd*(o.wrap||0),sd*0.1]); loops.push(lp); add(lp,sweepGeo(path([[sd*0.01,0,0],[sd*0.08,0.004,0.006],[sd*0.165,0,0]]),{n:22,m:28,rx:h,ry:t,e:0.9,capK:0.8,wob:(u,a)=>-0.1*Math.exp(-Math.pow(Math.cos(a)/0.22,2))*(1-u)}),m); });
  if(o.ends!==false) [-1,1].forEach(sd=>{ const e=node(g,[sd*0.012,-0.016,0.002],o.endTurn||null); add(e,sweepGeo(path([[0,0,0],[sd*0.035,-0.05,0.004],[sd*0.075,-0.115,0]]),{n:14,m:16,rx:prof([0,0.016],[1,0.034]),ry:()=>0.009,e:0.7,capK:0.3}),m); });
  add(g,new T.SphereGeometry(0.036,22,16),k,[0,0,0.014],null,[0.9,1.1,0.8]); g.scale.setScalar(o.size||1); g.userData.loops=loops; g.userData.tails=[]; return g; }
function bowMotion(g, b, amt){ amt=amt||1; b.userData.loops.forEach((l,i)=>{ const s=i?1:-1; move(g,l,"rz",{calm:[0,0.03*amt,1.3,i],glad:[s*0.14*amt,0.05*amt,5,i],sleepy:[-s*0.2*amt,0.015,0.8,i],resting:[-s*0.05,0.02*amt,0.9,i]},["flap",s*0.2*amt,0.9,3]); });
  b.userData.tails.forEach((t,i)=>{ t.r.J.forEach((j,k)=>move(g,j,"rz",{calm:[0,0.05*(k+1)*amt,1.4,i*1.3-k*0.7],glad:[t.sd*0.05,0.08*(k+1)*amt,4.5,i-k*0.7],sleepy:[-t.sd*0.05,0.02*(k+1),0.7,i-k*0.7],resting:[0,0.03*(k+1)*amt,1,i-k*0.7]},["shake",t.sd*0.2*amt,1.1,2,k*0.05])); }); }
function wingShape(){ const s=new T.Shape();
  s.moveTo(0,0.04); s.quadraticCurveTo(0.22,0.34,0.62,0.3);
  s.quadraticCurveTo(0.6,0.15,0.47,0.15); s.quadraticCurveTo(0.45,0.02,0.32,0.05);
  s.quadraticCurveTo(0.27,-0.09,0.14,-0.05); s.quadraticCurveTo(0.06,-0.1,0,0.04); return s; }
const batShape=()=>{ const s=new T.Shape(); s.moveTo(0,0.12); s.quadraticCurveTo(0.25,0.42,0.62,0.36); s.quadraticCurveTo(0.52,0.22,0.48,0.07);
  s.quadraticCurveTo(0.39,0.15,0.31,0.0); s.quadraticCurveTo(0.22,0.08,0.14,-0.07); s.quadraticCurveTo(0.08,0.02,0,0.0); s.lineTo(0,0.12); return s; };
const extr=(s,d,b,seg,cs)=>{ const g=new T.ExtrudeGeometry(s,{depth:d,bevelEnabled:b>0,bevelThickness:b,bevelSize:b,bevelSegments:seg||2,curveSegments:cs||12}); g.translate(0,0,-d/2); return g; };
/* a feathered wing: body with a tinted rim that shows from both sides */
function wing(c){ const w=new T.Group(); const rm=basic(c.b); const G=extr(wingShape(),0.025,0.008); const rim=add(w,G,rm,[-0.018,-0.012,0],null,[1.06,1.1,0.55]); rim.userData.noOutline=true;
  add(w,G,mat(c.a,{roughness:0.5}));
  [1,-1].forEach(k=>{ const f=add(w,new T.TorusGeometry(0.07,0.007,4,16,PI*0.8),rm,[0.3,0.16,k*0.0215],[0,0,2.4]); f.userData.noOutline=true; });
  return w; }
/* a pair of wings on the back that flap; make(s) returns one wing reaching toward +x. m: [pose, size, speed] per mood */
function wingPair(g, make, y, sweep, m){ const back=node(g,[0,y,-0.47]);
  [-1,1].forEach(s=>{ const piv=node(back,[s*0.06,0,0],[0,s*sweep,0]); const w=make(s); w.scale.x*=s; const lift=node(piv); lift.add(w);
    const q=k=>[s*m[k][0],s*m[k][1],m[k][2]]; move(g,piv,"ry",{calm:q("calm"),glad:q("glad"),sleepy:q("sleepy"),resting:q("resting")},["flap",s*0.45,1.0,3]);
    const z=k=>[s*m[k][3],s*m[k][1]*0.35,m[k][2],1.1]; move(g,lift,"rz",{calm:z("calm"),glad:z("glad"),sleepy:z("sleepy"),resting:z("resting")},["kick",s*0.1,0.9]); });
  return back; }
/* glasses arms: leave the rim's outer edge (off the surface) and come in to rest on the pill round the side */
function temples(g, m, y, off, a0){ a0=a0||0.56; const a1=1.45;
  [-1,1].forEach(sd=>{ const pts=[]; for(let i=0;i<=8;i++){ const u=i/8, az=sd*(a0+(a1-a0)*u), r=R+off*(1-u)+0.012*u; pts.push(V(Math.sin(az)*r, y+0.02*u, Math.cos(az)*r)); }
    add(g,new T.TubeGeometry(new T.CatmullRomCurve3(pts),28,0.011,6,false),m); }); }
/* spectacles slide down when Piru dozes and are pushed back up when something nice happens */
const specs=(g,n)=>{ move(g,n,"py",{calm:[0],glad:[0.008,0.004,5],sleepy:[-0.035,0.004,0.8],resting:[-0.01]},["shake",0.05,0.8,2]); };
/* a soft pointed hat in one piece: stands up, folds over and hangs, with bands of colour */
function softHat(g, pts, rad, bands, joints, o){ const d=dome(g,0,0); const c=path(pts), r=rig(d,c,joints); bands.forEach(([u0,u1,m],i)=>flex(d,sweepGeo(c,{n:60,m:36,rx:rad,u0,u1,cap0:false,cap1:i===bands.length-1,wob:o&&o.wob}),m,r)); return {d,c,r}; }
/* k > 0 hangs to the right, k < 0 to the left; the hanging end swings out and falls back, never into the hat */
const flop=(g,r,from,k)=>{ for(let i=from;i<r.n;i++){ const f=(i-from+1)/(r.n-from); move(g,r.J[i],"rz",{calm:[0.02*f*k,0.035*f*k,1.5,-i*0.6],glad:[0.13*f*k,0.09*f*k,4.2,-i*0.6],sleepy:[0,0.012*f*k,0.8,-i*0.6],resting:[0.01*f*k,0.02*f*k,1,-i*0.6]},["flap",0.3*f*k,1.3,2,i*0.03]); } };
const ribs=(n,k)=>v=>{ const a=Math.atan2(v.x,v.z); const m=1+k*Math.cos(a*n); v.x*=m; v.z*=m; };
/* a knit cap shell over the dome with a rolled, ribbed cuff */
function knitCap(d, shellM, cuffM, tall){ const r=0.525, yb=0.17;
  add(d,ripple(new T.SphereGeometry(r,144,24,0,TAU,0,Math.acos(yb/r)),ribs(24,0.007)),shellM,null,null,[1,tall||1,1]);
  const cr=Math.sqrt(r*r-yb*yb)+0.005; add(d,ripple(new T.TorusGeometry(cr,0.058,14,168),v=>{ const a=Math.atan2(v.y,v.x), c=V(Math.cos(a)*cr,Math.sin(a)*cr,0); const dd=v.clone().sub(c).multiplyScalar(1+0.07*Math.cos(a*42)); v.copy(c.add(dd)); }),cuffM,[0,yb,0],[PI/2,0,0],[1,1,1.25]); return r; }
const lobe = (rx,ry,turn) => { const s=new T.Shape(); s.absellipse(rx,0,rx,ry,0,TAU,false,0); const g=new T.ShapeGeometry(s,20); if(turn) g.rotateZ(turn); return g; };
/* an animal ear in one piece: outer shell, soft inside set into the front, bends along its length */
function ear(parent, pts, wd, th, outer, inner, joints, o){ o=o||{}; const c=path(pts), r=rig(parent,c,joints); flex(parent,sweepGeo(c,{n:30,m:24,rx:wd,ry:th,cap0:false,capK:o.capK===undefined?0.8:o.capK}),outer,r);
  const a=o.in0===undefined?0.08:o.in0, b=o.in1||0.9, k=o.inW||0.62; flex(parent,sweepGeo(c,{n:30,m:20,u0:a,u1:b,rx:u=>wd(u)*k*Math.min(1,0.75+(u-a)*3),ry:u=>th(u)*0.55,shift:u=>th(u)*0.62}),inner,r); return r; }

/* ---------- the wardrobe: any number of pieces at once; two pieces are kept apart only when they share a seat or would cross ---------- */
/* build(g, K, pill, c, style): c = the chosen colours. colors: [name, colours]; styles: [id, name] */
const W = {head:{}, face:{}, neck:{}, back:{}, tail:{}, extra:{}};
const def = (slot, id, name, at, o, build) => { W[slot][id] = Object.assign({slot, id, name, at, build, styles:[["","Standard"]]}, o); };

/* --- head --- */
def("head","ribbon","Ribbon",0,{colors:[["Berry",{a:0xE0487F,b:0xA9275C,k:0xEE6A9A}],["Black",{a:0x3A3148,b:0x211B2C,k:0x51465F}],["White",{a:0xFFFFFF,b:0xE3D6E6,k:0xFFF3F8}],["Lilac",{a:0xB79CEB,b:0x8464C4,k:0xCDB9F4}],["Red",{a:0xE23B4E,b:0xA31F33,k:0xF05F6E}],["Sky",{a:0x7FC4EE,b:0x4A93C4,k:0xA3D8F6}]]},(g,K,pill,c)=>{
  const p=node(g); const d=V(0.48,0.76,0.52).normalize(); p.position.set(d.x*(R+0.03),HALF+d.y*(R+0.03),d.z*(R+0.03)); const z=d.clone().multiplyScalar(0.62).add(V(0,0.08,0.75)).normalize(), x=V(0,1,0).cross(z).normalize(), y=z.clone().cross(x); p.quaternion.setFromRotationMatrix(new T.Matrix4().makeBasis(x,y,z));
  const b=bow(p,c,{size:1.12,wrap:0.3}); b.rotation.z=-0.42; b.position.z=0.075; b.userData.finish(g,0.022); bowMotion(g,b); });
def("head","sprout","Sprout",5,{colors:[["Leaf",{a:0x7CC98B}],["Autumn",{a:0xE8A04C}],["Sakura",{a:0xFF9DBE}]]},(g,K,pill,c)=>{ const d=dome(g,0,0); const m=mat(c.a,{roughness:0.6}); const s=node(d,[0,0.48,0]); const cv=path([[0,0,0],[0.01,0.08,0],[0,0.16,0]]), r=rig(s,cv,2);
  flex(s,sweepGeo(cv,{n:10,m:10,rx:prof([0,0.022],[1,0.014]),cap0:false}),m,r);
  [-1,1].forEach(k=>{ const lf=onTip(r,node(s,null,[0,0,-k*0.75]),V(k*0.012,0.16,0)); const wd=prof([0,0.012],[0.35,0.085],[0.7,0.066],[1,0.002]); slab(lf,(u,v)=>{ const w=(v-0.5)*2; return V(w*wd(u),u*0.27,-0.05*Math.sin(u*PI*0.9)*Math.min(1,u*4)+0.028*Math.abs(w)*Math.sin(u*PI)); },14,8,0.014,m,m,{flip:true});
    move(g,lf,"rz",{calm:[0,0.04,1.5,k],glad:[-k*0.03,0.09,6,k],sleepy:[-k*0.75,0.02,0.8,k],resting:[-k*0.2,0.04,1,k]},["flap",-k*0.4,1.1,3]); });
  move(g,r.J[0],"rz",{calm:[0,0.05,1.5],glad:[0,0.09,4],sleepy:[0.12,0.03,0.7],resting:[0,0.03,1]}); move(g,r.J[1],"rz",{calm:[0,0.06,1.5,-0.7],glad:[0,0.1,4,-0.7],sleepy:[0.25,0.03,0.7,-0.7],resting:[0,0.04,1,-0.7]},["shake",0.4,1.1,2.5]); });
def("head","beanie","Beanie",10,{colors:[["Lilac",{a:0x9B7FE0,b:0xCDBBF4,k:0xFFF6F1}],["Pink",{a:0xF58BB0,b:0xFFC6D9,k:0xFFFFFF}],["Black",{a:0x3A3148,b:0x5A4E6C,k:0x8D7FA3}],["Oat",{a:0xD9BE97,b:0xF1E2C8,k:0xFFF9EE}],["Sage",{a:0x86B29A,b:0xBFDCCB,k:0xF6FFF9}]]},(g,K,pill,c)=>{ const d=dome(g,0,0); const r=knitCap(d,mat(c.a,{roughness:0.95}),mat(c.b,{roughness:0.95}),1.16);
  const p=node(d,[0,r*1.16-0.02,0]); add(p,fluffBall(0.12),mat(c.k,{roughness:1}),[0,0.09,0]); move(g,p,"rz",{calm:[0,0.05,1.4],glad:[0,0.16,5],sleepy:[0.25,0.03,0.7],resting:[0.05,0.03,0.9]},["shake",0.55,1.2,3]); move(g,p,"rx",{calm:[0,0.03,1.1,1],glad:[0,0.08,4,1],sleepy:[0.1,0.02,0.6],resting:[0,0.02,0.9]}); });
def("head","beret","Beret",25,{colors:[["Teal",{a:0x2F8FA5}],["Red",{a:0xD8404F}],["Black",{a:0x3A3148}],["Pink",{a:0xF58BB0}],["Mustard",{a:0xE0A93E}]]},(g,K,pill,c)=>{ const d=dome(g,-0.2,0.04); const m=mat(c.a,{roughness:0.9}); const p=node(d,[0,0.28,0]);
  const geo=turned([[0.385,0.0],[0.405,0.035],[0.43,0.06],[0.52,0.13],[0.53,0.2],[0.44,0.275],[0.25,0.315],[0.0,0.325]],64,{n:40}); ripple(geo,v=>{ const a=Math.atan2(v.x,v.z), k=clamp(v.y/0.3,0,1); const m2=1+0.022*Math.sin(a*5+0.6)*k; v.x=v.x*m2+0.06*k; v.z*=m2; v.y-=0.05*k*clamp(v.x/0.5,0,1); }); add(p,geo,m);
  add(p,sweepGeo(path([[0.05,0.3,0],[0.055,0.36,0],[0.075,0.4,0]]),{n:8,m:10,rx:prof([0,0.026],[1,0.017])}),m); add(d,new T.TorusGeometry(0.392,0.024,10,56),m,[0,0.29,0],[PI/2,0,0]);
  move(g,p,"rz",{calm:[0,0.012,1.3],glad:[0.02,0.03,4.5],sleepy:[-0.05,0.01,0.7],resting:[-0.02,0.01,0.9]},["kick",0.1,0.7]); move(g,p,"sy",{calm:[0,0.015,1.3],glad:[0.04,0.04,4.5],sleepy:[-0.08,0.01,0.7],resting:[-0.03,0.01,0.9]},["shake",0.2,0.9,2]); });
const furs=[["Match Piru",{skin:true,i:0xFFD9E5}],["White",{a:0xFFFFFF,b:0xFFE3EC,i:0xFFC2D6}],["Black",{a:0x3A3148,b:0x5A4E6C,i:0xF59DBB}],["Ginger",{a:0xF0A35C,b:0xFFF3E2,i:0xFFD0C2}],["Gray",{a:0xA9A6B8,b:0xEDEBF4,i:0xFFC9D8}]];
def("head","catears","Cat ears",30,{colors:furs},(g,K,pill,c)=>{ const d=dome(g,0,0); const outer=c.skin?skinMat(K.top,{roughness:0.45}):mat(c.a,{roughness:0.6}), inner=mat(c.i,{roughness:0.7});
  const sh=root=>{ const q=new T.Shape(); q.moveTo(-0.15,0); q.quadraticCurveTo(-0.12,0.2,0,0.27); q.quadraticCurveTo(0.12,0.2,0.15,0); if(root){ q.lineTo(0.13,-0.1); q.lineTo(-0.13,-0.1); } q.lineTo(-0.15,0); return q; };
  const upright=(g,h)=>{ const P=g.attributes.position, us=[]; for(let i=0;i<P.count;i++) us.push(clamp(P.getY(i)/h,0,1)); g.userData.us=us; return g; };
  [-1,1].forEach(s=>{ const a=s*0.62; const e=node(d,[Math.sin(a)*0.45,Math.cos(a)*0.45,-0.03],[0,0,-a*0.75]); const r=rig(e,path([[0,0,0],[0,0.15,0],[0,0.29,0]]),3);
    const og=finer(extr(sh(true),0.08,0.02,3,14),0.05), ig=finer(extr(sh(),0.012,0.003,2,14),0.05); ig.scale(0.6,0.6,1); ig.translate(0,0.035,0.058); flex(e,upright(og,0.29),outer,r); flex(e,upright(ig,0.29),inner,r);
    /* pricked when glad, flat and out to the side when sleepy; a twitch now and then */
    move(g,e,"rz",{calm:[0,0.025,1.1,s],glad:[s*0.1,0.05,5,s],sleepy:[-s*0.34,0.015,0.7,s],resting:[-s*0.12,0.02,0.8,s]},["shake",s*0.22,0.8,3]);
    move(g,r.J[1],"rz",{calm:[0,-s*0.38,s>0?1.45:1.05,s>0?0:2,"flick"],glad:[0,-s*0.3,2.6,s,"flick"],sleepy:[-s*0.14,-s*0.25,0.6,s,"flick"],resting:[0,-s*0.3,0.8,s*2,"flick"]},["shake",-s*0.25,0.9,2.5,0.05]);
    move(g,e,"ry",{calm:[0,s*0.07,0.45,s],glad:[-s*0.06],sleepy:[-s*0.12],resting:[-s*0.05,s*0.04,0.4]}); }); });
def("head","cap","Cap",40,{styles:[["curved","Curved"],["flat","Flat"],["back","Backwards"]],colors:[["Pink",{a:0xF58BB0,b:0xDE5F8C,k:0xFFFFFF}],["Black",{a:0x3A3148,b:0x2A2236,k:0xF58BB0}],["White",{a:0xFFFFFF,b:0xF58BB0,t:0xF58BB0,k:0xF0628F}],["Denim",{a:0x5D83B8,b:0x3F6294,k:0xFFFFFF}],["Red",{a:0xE0465A,b:0xB52D42,k:0xFFFFFF}],["Lilac",{a:0xB79CEB,b:0x8E70CF,k:0xFFFFFF}],["Teal",{a:0x2F8FA5,b:0x226F82,k:0xFFFFFF}]]},(g,K,pill,c,style)=>{
  const d=dome(g,0,0); const h=node(d,null,[-0.05,style==="back"?PI:0,0]); const m=mat(c.a,{roughness:0.8}), v=mat(c.b,{roughness:0.8}); const r=0.53, yb=0.15, rim=Math.sqrt(r*r-yb*yb);
  /* crown: six panels, the two in front stand a little taller */
  const lift=(az,el)=>1+0.05*Math.pow(Math.max(0,Math.cos(az)),2)*Math.sin(clamp((el-0.28)/0.95,0,1)*PI); const on=(az,el,o)=>{ const k=(r+(o||0))*lift(az,el); return V(Math.sin(az)*Math.cos(el)*k, Math.sin(el)*k, Math.cos(az)*Math.cos(el)*k); };
  const e0=Math.asin(yb/r); const pos=(u,w)=>on(u*TAU,e0+(PI/2-e0)*w); const cg=sheetGeo((u,w)=>pos(u,Math.min(0.999,w)),72,18,0.022,{loop:true}); add(h,cg.top,m); add(h,cg.bottom,v);
  for(let i=0;i<6;i++){ const az=i/6*TAU; const pts=[]; for(let k=0;k<=10;k++){ const q=on(az,e0+(PI/2-e0)*k/10,0.013); pts.push([q.x,q.y,q.z]); } add(h,sweepGeo(path(pts),{n:20,m:6,rx:()=>0.0055}),v).userData.noOutline=true; }
  add(h,new T.SphereGeometry(0.04,16,10),v,[0,r+0.012,0],null,[1,0.55,1]); add(h,new T.TorusGeometry(rim+0.004,0.013,8,72),v,[0,yb+0.004,0],[PI/2,0,0]);
  /* peak: grows out of the front rim along its whole width, so there is nothing to see through */
  const A=1.3, curve=style==="flat"?0.04:0.44, len=style==="flat"?0.37:0.34; const pk=node(h,[0,yb,rim*0.72]);
  /* how far it reaches past the rim at each side, and it only drops as far as it reaches: at the temples it is the rim */
  const pf=(u,w)=>{ const az=(u-0.5)*2*A, q=Math.max(0,Math.cos(az/A*PI/2)), out=w*Math.pow(q,0.8); const k=rim-0.03+0.03*Math.min(1,w*6)+out*len; const x=Math.sin(az)*k, z=Math.cos(az)*k; return V(x, 0.004-0.045*out-curve*x*x*out*(1.5-0.5*w)-(style==="flat"?0:0.05*w*w*q), z-rim*0.72); };
  slab(pk,pf,56,12,0.024,mat(c.b,{roughness:0.9}),mat(c.t||c.a,{roughness:0.8})).forEach(x=>{ x.userData.hinged=true; }); [0.55,0.78].forEach(w=>{ const pts=[]; for(let i=2;i<=18;i++){ const q=pf(i/20,w); pts.push([q.x,q.y+0.0125,q.z]); } add(pk,sweepGeo(path(pts),{n:28,m:5,rx:()=>0.0035}),v).userData.noOutline=true; });
  if(style!=="back"){ const q=on(0,0.66,0.02); const hp=add(h,HEART,mat(c.k,{roughness:0.5}),[q.x,q.y,q.z],[-0.62,0,0],0.55); hp.userData.badge=true; }
  else { /* the gap at the back, now in front: Piru shows through above the strap */ const ap=new T.Group(); h.add(ap); const arch=(u,w)=>{ const az=PI+(u-0.5)*0.62, el=e0+0.1+w*0.3*Math.sqrt(Math.max(0,1-Math.pow((u-0.5)*2,2))); return on(az,el,0.012); }; slab(ap,arch,20,8,0.008,skinMat(K.top,{roughness:0.32}),null);
    const pts=[]; for(let i=0;i<=20;i++){ const q=arch(i/20,1); pts.push([q.x,q.y,q.z]); } add(ap,sweepGeo(path(pts),{n:30,m:8,rx:()=>0.011}),v); }
  move(g,pk,"rx",{calm:[0,0.012,1.4],glad:[-0.09,0.03,5],sleepy:[0.12,0.008,0.7],resting:[0.05,0.01,0.9]},["shake",-0.16,0.8,2]); move(g,h,"py",{calm:[0],glad:[0.006,0.004,5],sleepy:[0],resting:[0]},["kick",0.07,0.55]); });
def("head","flowers","Flower crown",55,{colors:[["Garden",{p:[0xFFFFFF,0xFF9DBE,0xC9B3F2],k:0xFFD86B}],["Roses",{p:[0xE8506F,0xFF9DBE,0xFFFFFF],k:0xFFE3A3}],["Violets",{p:[0x9B7FE0,0xC9B3F2,0xFFFFFF],k:0xFFD86B}],["Daisies",{p:[0xFFFFFF,0xFFFFFF,0xFFF3C4],k:0xFFC233}],["Midnight",{p:[0x4A3D63,0x8464C4,0xD8407A],k:0xFFE3A3}]]},(g,K,pill,c)=>{ const d=dome(g,0,-0.1); const yd=0.31, r=dR(yd)+0.035, el=Math.asin(yd/R), n=10;
  add(d,new T.TorusGeometry(dR(yd)+0.01,0.018,6,48),mat(0x6BB58A,{roughness:0.8}),[0,yd,0],[PI/2,0,0]);
  const petal=ripple(new T.SphereGeometry(0.05,16,12),v=>{ const k=clamp(v.x/0.05,-1,1); v.x*=1.25; v.y*=1.12-0.3*Math.max(0,-k); v.z=v.z*0.34+0.012*k*k; }); const lm=mat(C.leaf,{roughness:0.8});
  const lw=prof([0,0.004],[0.45,0.036],[1,0.002]);
  for(let i=0;i<n;i++){ const az=i/n*TAU; const f=node(d,[Math.sin(az)*r,yd+0.02,Math.cos(az)*r]); f.rotation.order="YXZ"; f.rotation.set(-el,az,0); const fl=node(f,null,[0,0,i*0.9]);
    const pm=mat(c.p[i%c.p.length],{roughness:0.7}); for(let k=0;k<5;k++){ const a=k/5*TAU; add(fl,petal,pm,[Math.cos(a)*0.05,Math.sin(a)*0.05,0],[0,0,a]); }
    add(fl,new T.SphereGeometry(0.031,14,10),mat(c.k,{roughness:0.8}),[0,0,0.014],null,[1,1,0.7]); f.scale.setScalar(i%2?0.82:0.97);
    move(g,f,"s",{calm:[0,0.02,1.4,i],glad:[0.02,0.03,4,i*1.3],sleepy:[-0.2,0.01,0.7,i],resting:[-0.05,0.015,0.9,i]},["kick",-0.22,0.7,1,(i%5)*0.05]); move(g,fl,"rz",{calm:[0,0.08,0.8,i],glad:[0,0.2,2.5,i],sleepy:[0,0.03,0.5,i],resting:[0,0.05,0.6,i]},["shake",0.6,1.2,1.5]);
    const az2=az+PI/n; [-1,1].forEach(s=>{ const l=node(d,[Math.sin(az2)*(r-0.03),yd,Math.cos(az2)*(r-0.03)]); l.rotation.order="YXZ"; l.rotation.set(-el+0.25,az2,-s*0.9); slab(l,(u,v)=>V((v-0.5)*2*lw(u),u*0.12,0.02*Math.sin(u*PI)),8,4,0.012,lm,lm,{flip:true}); }); } });
def("head","headphones","Headphones",65,{styles:[["","Classic"],["kitty","Kitty"]],colors:[["White",{a:0xFFFFFF,b:0xEE5F95,p:0xF6D3E0}],["Black",{a:0x3A3148,b:0xF58BB0,p:0x5A4E6C}],["Pink",{a:0xF9A8C4,b:0xFFFFFF,p:0xFFDCE8}],["Lilac",{a:0xB79CEB,b:0xFFFFFF,p:0xE3D7FA}],["Mint",{a:0x86D3B7,b:0xFFFFFF,p:0xD5F3E8}]]},(g,K,pill,c,style)=>{ const w=mat(c.a,{roughness:0.35}), pad=mat(c.p,{roughness:0.9}), hm=mat(c.b,{roughness:0.35});
  const y=0.36; const arc=(rr)=>{ const pts=[]; for(let i=0;i<=16;i++){ const a=PI*(1-i/16); pts.push([Math.cos(a)*rr, 0.45+Math.sin(a)*rr, -0.19*Math.pow(Math.max(0,Math.sin(a)),0.6)]); } /* leans back, behind any ears */ pts[0][1]=pts[16][1]=y+0.1; return path(pts); };
  add(g,sweepGeo(arc(0.622),{n:60,m:20,rx:()=>0.04,ry:()=>0.022,F:V(-1,0,0),e:0.7}),w); /* band */ add(g,sweepGeo(arc(0.588),{n:50,m:20,u0:0.26,u1:0.74,rx:()=>0.045,ry:()=>0.03,F:V(-1,0,0),e:0.8}),pad);
  const shell=turned([[0.165,-0.012],[0.176,0.0],[0.168,0.05],[0.13,0.092],[0.07,0.112],[0,0.115]],44,{n:26}), ring=new T.TorusGeometry(0.132,0.046,14,44);
  [-1,1].forEach(s=>{ const cup=node(g,[s*0.5,y,0],[0,0,-s*0.02]); /* a cup: rounded shell, deep soft cushion pressed to the side */
    add(cup,ring,pad,[s*0.052,0,0],[0,PI/2,0],[1,1,1.25]); const sh=add(cup,shell,w,[s*0.075,0,0],[0,0,-s*PI/2]); const rm=add(cup,new T.TorusGeometry(0.118,0.01,8,44),hm,[s*0.173,0,0],[0,PI/2,0]);
    add(cup,HEART,hm,[s*0.194,0,0],[0,s*PI/2,0],0.52); /* yoke */ const yk=path([[s*0.128,0.05,0.176],[s*0.14,0.15,0.13],[s*0.14,0.195,0],[s*0.14,0.15,-0.13],[s*0.128,0.05,-0.176]]); add(cup,sweepGeo(yk,{n:30,m:10,rx:()=>0.016}),w);
    [1,-1].forEach(k=>add(cup,new T.SphereGeometry(0.024,12,8),hm,[s*0.128,0.045,k*0.176]));
    move(g,cup,"s",{calm:[0,0.008,1.6],glad:[0.02,0.05,8],sleepy:[0],resting:[0,0.01,1]},["shake",0.08,0.9,3]);
    if(style==="kitty"){ const a=s*0.5; const e=node(g,[Math.sin(a)*0.635,0.45+Math.cos(a)*0.635,-0.176],[0,0,-a]); const r=ear(e,[[0,-0.01,0],[0,0.08,0],[0,0.17,0]],prof([0,0.1],[0.4,0.078],[0.8,0.036],[1,0.016]),prof([0,0.034],[1,0.014]),w,hm,2,{in0:0.16,in1:0.84}); move(g,r.J[1],"rz",{calm:[0,0.04,1.5,s],glad:[0,0.16,8,s],sleepy:[-s*0.25],resting:[0,0.03,1]},["shake",s*0.4,0.9,3]); } }); });
def("head","party","Party hat",80,{colors:[["Sky",{a:0x7FD6E8,b:0xFFFFFF,k:0xF0628F,t:0xFFD86B}],["Pink",{a:0xF9A8C4,b:0xFFFFFF,k:0xFFFFFF,t:0xFFD86B}],["Lilac",{a:0xB79CEB,b:0xFFFFFF,k:0xFFE08A,t:0xFFFFFF}],["Mint",{a:0x9BE0C4,b:0xFFFFFF,k:0xF58BB0,t:0xF58BB0}]]},(g,K,pill,c)=>{ const d=dome(g,0.2,0); const ht=0.54, rb=0.28, y0=0.40; const h=node(d,[0,y0,0]);
  const m=mat(c.a,{roughness:0.5}), dots=mat(c.k,{roughness:0.6}); add(h,turned([[rb,0],[rb*0.5,ht*0.5],[0.022,ht*0.955],[0,ht]],56,{sharp:true}),m); add(h,fluffRing(rb+0.002,0.03,0.05),mat(c.b,{roughness:1}),[0,0.008,0],[PI/2,0,0]);
  const n=10, u=0.24; for(let i=0;i<n;i++){ const a=i/n*TAU+PI/n, rr=rb*(1-u)+0.004; const p=add(h,new T.SphereGeometry(0.03,16,12),dots,[Math.sin(a)*rr,u*ht,Math.cos(a)*rr]); move(g,p,"s",{calm:[0],glad:[0.1,0.18,6,i*TAU/n*2],sleepy:[0],resting:[0]},["kick",0.4,0.6,1,i*0.03]); }
  const pm=node(h,[0,ht-0.01,0]); add(pm,fluffBall(0.066),mat(c.t,{roughness:1}),[0,0.035,0]); move(g,pm,"rz",{calm:[0,0.1,1.5],glad:[0,0.4,6],sleepy:[0.3,0.03,0.7],resting:[0,0.05,1]},["shake",0.9,1.1,3]);
  move(g,h,"rz",{calm:[0,0.012,1.4],glad:[0,0.05,5],sleepy:[0.05,0.01,0.7],resting:[0,0.01,0.9]},["shake",0.12,1,2]); move(g,h,"sy",{calm:[0],glad:[0.02,0.02,5],sleepy:[-0.03],resting:[0]},["shake",0.16,0.8,2]);
  /* confetti out of the tip when Piru is pleased */
  const cols=[0xF0628F,0xFFD86B,0x7FD6E8,0xB79CEB,0x9BE0C4,0xFFFFFF].map(x=>mat(x,{roughness:0.6,side:T.DoubleSide})); const cf=node(h,[0,ht+0.04,0]); const G=[new T.BoxGeometry(0.05,0.03,0.006),new T.CylinderGeometry(0.02,0.02,0.006,10),new T.BoxGeometry(0.018,0.075,0.006)];
  let seed=7; const rnd=()=>{ seed=(seed*16807)%2147483647; return seed/2147483647; };
  for(let i=0;i<34;i++){ const q=add(cf,G[i%3],cols[i%6],null,[rnd()*6,rnd()*6,0]); q.userData.confetti=true; q.userData.noOutline=true; const a=rnd()*TAU, s=0.45+rnd()*0.8, up=0.75+rnd()*0.8, D=1.7+rnd()*0.6; const still={calm:[0]};
    move(g,q,"vis",still,["show",1,D]); move(g,q,"px",still,["fly",Math.sin(a)*s,D]); move(g,q,"pz",still,["fly",Math.cos(a)*s,D]); move(g,q,"py",still,["fly",up*1.35,D]); move(g,q,"py",still,["fall",-up*1.35-1.4-rnd()*0.5,D]); move(g,q,"rx",still,["fly",8+rnd()*8,D]); move(g,q,"ry",still,["fly",4+rnd()*8,D]); }
  });
def("head","bunny","Bunny ears",90,{colors:[["White",{a:0xFFFFFF,i:0xFFC2D6}],["Match Piru",{skin:true,i:0xFFD9E5}],["Brown",{a:0xA87B5D,i:0xF1CDB6}],["Black",{a:0x3A3148,i:0xF59DBB}],["Gray",{a:0xA9A6B8,i:0xFFC9D8}]]},(g,K,pill,c)=>{ const d=dome(g,0,0); const w=c.skin?skinMat(K.top,{roughness:0.45}):mat(c.a,{roughness:0.65}), p=mat(c.i,{roughness:0.75});
  [-1,1].forEach(s=>{ const a=s*0.36; const e=node(d,[Math.sin(a)*0.43,Math.cos(a)*0.43,-0.03],[0,0,-a*0.6]);
    const c=path(s<0?[[0,-0.03,0],[0,0.2,0],[0,0.4,0],[0,0.55,0]]:[[0,-0.03,0],[0,0.15,0],[0.025,0.29,0],[0.12,0.4,0.01],[0.25,0.44,0.025],[0.35,0.43,0.035]]), r=rig(e,c,5);
    flex(e,sweepGeo(c,{n:40,m:28,rx:()=>0.115,ry:()=>0.052,cap0:false,roundEnd:true}),w,r); flex(e,sweepGeo(c,{n:40,m:24,u0:0.06,u1:0.985,rx:()=>0.066,ry:()=>0.022,shift:()=>0.038,cap0:false,roundEnd:true}),p,r);
    r.J.forEach((j,k)=>{ if(!k) return; const f=k/4; move(g,j,"rz",{calm:[0,0.035*f,1.3,s-k*0.5],glad:[s*0.05*f,0.09*f,4.5,s-k*0.5],sleepy:[-s*(s<0?0.3:0.12)*f,0.015*f,0.7,s-k*0.5],resting:[-s*0.1*f,0.03*f,0.9,s-k*0.5]},["shake",s*0.3*f,1.2,2.5,k*0.04]); });
    move(g,e,"rz",{calm:[0,0.02,0.9,s],glad:[s*0.08,0.04,4.5,s],sleepy:[-s*0.24,0.01,0.7],resting:[-s*0.06,0.02,0.8,s]},["shake",s*0.2,0.9,2]);
    move(g,r.J[2],"rx",{calm:[0,0.3,s>0?0.9:1.3,s,"flick"],glad:[0,0.2,2,s,"flick"],sleepy:[0.1],resting:[0,0.2,0.7,s,"flick"]}); }); });
def("head","straw","Straw hat",95,{colors:[["Rose",{a:0xF3DDA6,b:{a:0xF0628F,b:0xC63F70,k:0xF58BB0}}],["Navy",{a:0xF3DDA6,b:{a:0x3F4A80,b:0x2B2748,k:0x5A66A6}}],["Lilac",{a:0xF7EBCB,b:{a:0xB79CEB,b:0x8464C4,k:0xCDB9F4}}],["Black",{a:0xE9CF97,b:{a:0x3A3148,b:0x211B2C,k:0x51465F}}]]},(g,K,pill,c)=>{ const d=dome(g,-0.1,-0.12); const m=mat(c.a,{roughness:0.95}); const by=0.30;
  /* woven rounds: one ring after another from the crown out to the brim */
  const weave=(v)=>{ const s=Math.hypot(v.x,v.z)*1.0+v.y*1.0; const q=0.0045*Math.sin(s*95); const l=Math.hypot(v.x,v.z)||1; v.x+=v.x/l*q*0.4; v.z+=v.z/l*q*0.4; v.y+=q; };
  add(d,ripple(turned([[0.425,by-0.01],[0.42,by+0.06],[0.4,by+0.16],[0.33,by+0.25],[0.2,by+0.3],[0,by+0.315]],72,{n:60}),weave),m);
  const br=node(d,[0,by,0]); const bf=(u,v)=>{ const a=u*TAU, r=0.39+v*0.34; return V(Math.sin(a)*r, 0.012-0.075*v*v+0.02*v*Math.sin(a*3+0.5)+0.004*Math.sin(v*34), Math.cos(a)*r); }; slab(br,bf,96,22,0.02,m,mat(c.a,{roughness:1}),{loop:true}); add(br,new T.TorusGeometry(0.73,0.012,6,96),m,[0,-0.06,0],[PI/2,0,0]).visible=false;
  /* the band sits on top of the brim, all the way round */
  add(d,turned([[0.424,by-0.012],[0.44,by+0.0],[0.438,by+0.075],[0.432,by+0.118],[0.416,by+0.122]],72,{n:16}),mat(c.b.a,{roughness:0.65}));
  const bp=node(d,[Math.sin(0.55)*0.45,by+0.095,Math.cos(0.55)*0.45],[-0.1,0.55,0]); const b=puffBow(bp,c.b,{size:1.15,wrap:0.3,endTurn:[-1.25,0,0]}); bowMotion(g,b,0.35);
  move(g,br,"rx",{calm:[0,0.008,1.2],glad:[0,0.02,4.5],sleepy:[0.03,0.005,0.7],resting:[0.01,0.006,0.9]},["shake",0.05,0.9,2]); move(g,d,"py",{calm:[0],glad:[0.006,0.005,4.5],sleepy:[0],resting:[0]},["kick",0.06,0.6]); });
def("head","grad","Graduation cap",100,{colors:[["Midnight",{a:0x3A3050,k:0xF2C46B}],["Navy",{a:0x34437A,k:0xF2C46B}],["Berry",{a:0xB5366B,k:0xFFE3A3}],["White",{a:0xFFFFFF,k:0xF58BB0}]]},(g,K,pill,c)=>{ const d=dome(g,-0.1,-0.05); const m=mat(c.a,{roughness:0.65}), gold=metal(c.k,{roughness:0.45,metalness:0.2});
  add(d,turned([[0.4,0.31],[0.405,0.33],[0.37,0.4],[0.33,0.475]],56,{n:14}),m); const bd=new T.Shape(); const q=0.36, e=0.03; bd.moveTo(-q+e,-q); bd.lineTo(q-e,-q); bd.quadraticCurveTo(q,-q,q,-q+e); bd.lineTo(q,q-e); bd.quadraticCurveTo(q,q,q-e,q); bd.lineTo(-q+e,q); bd.quadraticCurveTo(-q,q,-q,q-e); bd.lineTo(-q,-q+e); bd.quadraticCurveTo(-q,-q,-q+e,-q); add(d,extr(bd,0.018,0.006,2),m,[0,0.485,0],[PI/2,0,PI/4]);
  add(d,new T.SphereGeometry(0.032,16,10),gold,[0,0.505,0],null,[1,0.6,1]); add(d,sweepGeo(path([[0,0.508,0],[0.09,0.512,0.09],[0.19,0.51,0.19],[0.262,0.503,0.262]]),{n:20,m:8,rx:()=>0.0095}),gold);
  const ts=node(d,[0.262,0.503,0.262]); const cv=path([[0,0,0],[0.022,-0.025,0.022],[0.027,-0.11,0.027],[0.027,-0.25,0.027]]), r=rig(ts,cv,4); flex(ts,sweepGeo(cv,{n:24,m:10,rx:prof([0,0.0095],[0.5,0.0095],[0.56,0.026],[0.62,0.022],[0.7,0.026],[1,0.04]),wob:(u,a)=>u>0.68?0.1*Math.cos(a*9):0,capK:0.2}),gold,r);
  r.J.forEach((j,k)=>{ const f=(k+1)/4; move(g,j,"rz",{calm:[0,0.09*f,1.5,-k*0.6],glad:[0,0.26*f,4.5,-k*0.6],sleepy:[0,0.04*f,0.7,-k*0.6],resting:[0,0.05*f,1,-k*0.6]},["shake",0.6*f,1.4,3,k*0.04]); }); move(g,d,"py",{calm:[0],glad:[0.006,0.005,4.5],sleepy:[0],resting:[0]},["kick",0.12,0.6]); });
def("head","nursecap","Nurse cap",140,{colors:[["White",{a:0xFFFFFF,b:0x2B2748,k:0xF0628F,w:{a:0xFFFFFF,b:0xCDB9CF}}],["Pink",{a:0xFFC9DA,b:0xF0628F,k:0xFFFFFF,w:{a:0xFFFFFF,b:0xF2B4C8}}],["Lilac",{a:0xDCCFF8,b:0x8464C4,k:0xF0628F,w:{a:0xFFFFFF,b:0xCDB9E6}}],["Black",{a:0x3A3148,b:0xF58BB0,k:0xF58BB0,w:{a:0x51465F,b:0x8D7FA3}}]]},(g,K,pill,c)=>{ const d=dome(g,-0.2,0.06); const white=mat(c.a,{roughness:0.5});
  add(d,turned([[0.392,0.295],[0.43,0.3],[0.432,0.325],[0.405,0.345],[0.385,0.42],[0.36,0.505],[0.338,0.522],[0.24,0.528],[0,0.53]],64,{n:54}),white);
  add(d,new T.TorusGeometry(0.368,0.013,8,64),mat(c.b,{roughness:0.5}),[0,0.48,0],[PI/2,0,0]);
  const cx=crossMesh(0.14,0.05,0.02,mat(c.k,{roughness:0.45})); cx.position.set(0,0.405,0.4); cx.rotation.x=-0.27; d.add(cx); move(g,cx,"s",{calm:[0,0.02,1.6],glad:[0.06,0.08,6],sleepy:[0],resting:[0]},["kick",0.35,0.6]);
  [-1,1].forEach(s=>{ const p=node(d,[s*0.388,0.385,0.15],[0,s*0.5,s*0.1]); const w=wing(c.w); w.scale.set(s*0.42,0.42,0.42); p.add(w); move(g,p,"rz",{calm:[0,s*0.08,2.4],glad:[s*0.12,s*0.24,9],sleepy:[-s*0.2,s*0.02,0.7],resting:[-s*0.06,s*0.04,1.1]},["flap",s*0.4,0.9,4]); }); });
def("head","witch","Witch hat",170,{colors:[["Plum",{a:0x5B3F8C,b:0xF0628F,k:0xF2C46B}],["Black",{a:0x3A3148,b:0x8464C4,k:0xF2C46B}],["Pink",{a:0xF9A8C4,b:0xFFFFFF,k:0xF0628F}],["Forest",{a:0x3F6B58,b:0xE0A93E,k:0xF6E3B4}]]},(g,K,pill,c)=>{ const d=dome(g,0.1,0); const m=mat(c.a,{roughness:0.85}); const y=0.41;
  /* brim with a gentle wave, then one cone that leans, curls over and hangs its tip */
  slab(d,(u,v)=>{ const a=u*TAU, r=0.2+v*0.42; return V(Math.sin(a)*r, y+0.012-0.05*v*v+0.035*v*v*Math.sin(a*2+0.4), Math.cos(a)*r); },80,14,0.024,m,mat(c.a,{roughness:0.95}),{loop:true});
  const cv=path([[0,y,0],[-0.004,y+0.16,0],[-0.01,y+0.32,0],[0.015,y+0.47,0],[0.1,y+0.585,0.01],[0.215,y+0.6,0.02],[0.3,y+0.53,0.03]]), r=rig(d,cv,6);
  flex(d,sweepGeo(cv,{n:64,m:36,cap0:false,rx:prof([0,0.335],[0.08,0.3],[0.3,0.212],[0.5,0.145],[0.7,0.088],[0.88,0.042],[1,0.014]),wob:(u,a)=>0.05*Math.sin(u*34+Math.cos(a))*Math.exp(-Math.pow((u-0.56)/0.13,2))}),m,r); for(let i=2;i<6;i++){ const f=(i-1)/4; move(g,r.J[i],"rz",{calm:[0,0.04*f,1.4,-i*0.6],glad:[0.13*f,0.08*f,4,-i*0.6],sleepy:[-0.2*f,0.02*f,0.7,-i*0.6],resting:[-0.05*f,0.03*f,0.9,-i*0.6]},["shake",0.36*f,1.3,2.5,i*0.03]); }
  add(d,turned([[0.322,y+0.02],[0.333,y+0.03],[0.318,y+0.078],[0.303,y+0.118],[0.288,y+0.12]],64,{n:16}),mat(c.b,{roughness:0.55}));
  const bk=new T.Shape(), o=(s,w,h,k)=>{ s.moveTo(-w+k,-h); s.lineTo(w-k,-h); s.quadraticCurveTo(w,-h,w,-h+k); s.lineTo(w,h-k); s.quadraticCurveTo(w,h,w-k,h); s.lineTo(-w+k,h); s.quadraticCurveTo(-w,h,-w,h-k); s.lineTo(-w,-h+k); s.quadraticCurveTo(-w,-h,-w+k,-h); }; o(bk,0.07,0.06,0.016); const hole=new T.Path(); o(hole,0.042,0.033,0.008); bk.holes.push(hole);
  add(d,extr(bk,0.012,0.006,2,6),metal(c.k),[0,y+0.07,0.337],[-0.3,0,0]); });
def("head","horns","Devil horns",190,{colors:[["Crimson",{a:0xC93A6E,b:0xF58BB0}],["Black",{a:0x3A3148,b:0x6B5D80}],["White",{a:0xFFF6F1,b:0xF9C6D6}],["Violet",{a:0x7A55C8,b:0xC9B3F2}]]},(g,K,pill,c)=>{ const d=dome(g,0,0); const m=mat(c.a,{roughness:0.35}), tip=mat(c.b,{roughness:0.35});
  [-1,1].forEach(s=>{ const a=s*0.6; const h=node(d,[Math.sin(a)*0.45,Math.cos(a)*0.45,0],[0,0,-a*0.9]); const cv=path([[0,-0.03,0],[s*0.045,0.07,0],[s*0.05,0.17,0],[-s*0.01,0.27,0]]); const rad=prof([0,0.1],[0.3,0.078],[0.7,0.042],[1,0.01]);
    add(h,sweepGeo(cv,{n:44,m:22,rx:rad,u1:0.72,cap0:false,cap1:false}),m); add(h,sweepGeo(cv,{n:44,m:22,rx:rad,u0:0.72,cap0:false}),tip);
    move(g,h,"s",{calm:[0,0.012,1.5,s],glad:[0.08,0.05,5,s],sleepy:[-0.08],resting:[-0.02,0.01,0.9]},["kick",0.2,0.7]); }); });
def("head","tophat","Top hat",215,{colors:[["Midnight",{a:0x3A3050,b:0xF0628F}],["White",{a:0xFFFFFF,b:0x3A3148}],["Berry",{a:0xB5366B,b:0xFFE3A3}],["Lilac",{a:0xA58BDE,b:0xFFFFFF}]]},(g,K,pill,c)=>{ const d=dome(g,-0.2,0); const h=node(d,[0,0.43,0]); const m=mat(c.a,{roughness:0.5});
  add(h,turned([[0.24,-0.02],[0.232,0.1],[0.236,0.24],[0.262,0.37],[0.262,0.392],[0.24,0.4],[0.1,0.402],[0,0.402]],60,{n:60}),m); slab(h,(u,v)=>{ const a=u*TAU, r=0.17+v*0.22; return V(Math.sin(a)*r, 0.01+0.065*v*v*Math.pow(Math.abs(Math.sin(a)),2), Math.cos(a)*r*0.98); },72,10,0.026,m,m,{loop:true});
  add(h,turned([[0.236,0.028],[0.246,0.034],[0.243,0.075],[0.243,0.11],[0.234,0.116]],60,{n:14}),mat(c.b,{roughness:0.5}));
  /* tips the hat */ move(g,h,"py",{calm:[0],glad:[0.01,0.008,4.5],sleepy:[0],resting:[0]},["kick",0.17,0.9]); move(g,h,"rz",{calm:[0,0.01,1.3],glad:[0,0.03,4.5],sleepy:[-0.05,0.006,0.7],resting:[-0.02,0.008,0.9]},["kick",-0.34,0.9]); });
def("head","frog","Frog hat",280,{colors:[["Green",{a:0x8FD694,b:0xB8E8B0}],["Pink",{a:0xF9A8C4,b:0xFFD3E1}],["Blue",{a:0x7FB8E8,b:0xB9DCF6}]]},(g,K,pill,c)=>{ const d=dome(g,0,0); const gr=mat(c.a,{roughness:0.9}); knitCap(d,gr,mat(c.b,{roughness:0.9}));
  [-1,1].forEach(s=>{ const e=node(d,[s*0.23,0.44,0.16]); add(e,new T.SphereGeometry(0.125,28,20),gr); const eye=node(e,[0,0.012,0.06]); add(eye,new T.SphereGeometry(0.086,24,16),mat(C.white,{roughness:0.3})); const p=node(eye,[0,0.004,0.058]); add(p,new T.SphereGeometry(0.046,18,12),mat(C.ink,{roughness:0.2}),null,null,[1,1.1,0.7]); add(p,new T.SphereGeometry(0.014,10,8),mat(C.white,{emissive:0xffffff,emissiveIntensity:0.6}),[0.014,0.02,0.03]);
    move(g,eye,"sy",{calm:[0,-0.92,1.3,0,"flick"],glad:[0.08,0.03,5],sleepy:[-0.72,0.04,0.7],resting:[-0.35,-0.5,0.9,0,"flick"]},["kick",0.2,0.6]); move(g,p,"px",{calm:[0,0.02,0.6],glad:[0,0.008,3],sleepy:[0],resting:[0,0.014,0.4]}); move(g,e,"s",{calm:[0,0.012,1.4,s],glad:[0.03,0.05,5,s],sleepy:[-0.05],resting:[0]},["shake",0.22,0.9,2.5]); });
  const pts=[]; for(let i=0;i<=10;i++){ const az=(i/10-0.5)*0.72, el=0.62-0.12*Math.cos((i/10-0.5)*PI); pts.push([Math.sin(az)*Math.cos(el)*0.529,Math.sin(el)*0.529,Math.cos(az)*Math.cos(el)*0.529]); } add(d,sweepGeo(path(pts),{n:24,m:8,rx:()=>0.01}),mat(C.ink,{roughness:0.5})).userData.noOutline=true; });
const stripes=(n,a,b)=>Array.from({length:n},(_,i)=>[i/n,(i+1)/n,i%2?b:a]);
def("head","nightcap","Nightcap",320,{colors:[["Lilac",{a:0x8E7CC3,b:0xB9A6E8,t:0xF1EAFD,k:0xFFFFFF}],["Pink",{a:0xF58BB0,b:0xFFC2D6,t:0xFFF1F6,k:0xFFFFFF}],["Mint",{a:0x6FBFA2,b:0xB3E3D2,t:0xF1FCF7,k:0xFFFFFF}],["Navy",{a:0x3F4A80,b:0x6A78B8,t:0xE6EAFA,k:0xFFFFFF}]]},(g,K,pill,c)=>{ const a=mat(c.a,{roughness:0.9}), b=mat(c.b,{roughness:0.9});
  const h=softHat(g,[[0,0.27,0],[0,0.44,0],[-0.02,0.6,0],[-0.12,0.745,0.01],[-0.3,0.785,0.03],[-0.475,0.68,0.05],[-0.565,0.49,0.06],[-0.6,0.28,0.06]],prof([0,0.425],[0.13,0.4],[0.3,0.285],[0.45,0.2],[0.65,0.135],[0.85,0.085],[1,0.045]),stripes(9,a,b),7,{wob:(u,t)=>0.05*Math.sin(u*40+2*Math.cos(t))*Math.exp(-Math.pow((u-0.43)/0.1,2))});
  add(h.d,fluffRing(0.425,0.068,0.04),mat(c.t,{roughness:1}),[0,0.285,0],[PI/2,0,0]); const p=onTip(h.r,node(h.d)); add(p,fluffBall(0.092),mat(c.k,{roughness:1}),[-0.005,-0.05,0]); flop(g,h.r,3,-0.8); move(g,h.r.J[3],"rx",{calm:[0,0.03,1.1],glad:[0,0.07,3.5],sleepy:[0,0.02,0.6],resting:[0,0.02,0.8]}); });
def("head","santa","Santa hat",340,{colors:[["Red",{a:0xE5475F,b:0xFFFFFF}],["Pink",{a:0xF58BB0,b:0xFFFFFF}],["Green",{a:0x4F9E78,b:0xFFFFFF}],["Black",{a:0x3A3148,b:0xF9C6D6}]]},(g,K,pill,c)=>{ const a=mat(c.a,{roughness:0.9}), f=mat(c.b,{roughness:1});
  const h=softHat(g,[[0,0.27,0],[0,0.44,0],[0.02,0.6,0],[0.12,0.735,0.01],[0.285,0.745,0.03],[0.41,0.63,0.05],[0.475,0.47,0.06]],prof([0,0.425],[0.15,0.395],[0.35,0.27],[0.52,0.185],[0.72,0.115],[0.88,0.07],[1,0.045]),[[0,1,a]],6,{wob:(u,t)=>0.055*Math.sin(u*36+2*Math.cos(t))*Math.exp(-Math.pow((u-0.48)/0.12,2))});
  add(h.d,fluffRing(0.425,0.075,0.06),f,[0,0.285,0],[PI/2,0,0]); const p=onTip(h.r,node(h.d)); add(p,fluffBall(0.098),f,[0.015,-0.05,0]); flop(g,h.r,3,0.8); move(g,h.r.J[3],"rx",{calm:[0,0.03,1.1],glad:[0,0.07,3.5],sleepy:[0,0.02,0.6],resting:[0,0.02,0.8]}); });
def("head","crown","Crown",365,{colors:[["Gold",{a:0xF2C46B,v:0xC93A6E,k:0xF0628F,j:0x7FD6E8}],["Silver",{a:0xDAD8E8,v:0x5B3F8C,k:0xB79CEB,j:0xF58BB0}],["Rose gold",{a:0xF2B5A7,v:0xA9275C,k:0xFFFFFF,j:0xF0628F}],["Black",{a:0x4A3F5C,v:0xC93A6E,k:0xE23B4E,j:0xE23B4E}]]},(g,K,pill,c)=>{ const d=dome(g,-0.28,0); const h=node(d,[0,0.405,0]); const gold=metal(c.a), n=5, r=0.275;
  /* one band whose top edge rises into five points */
  const H=a=>{ const x=Math.abs((((a*n/TAU)%1)+1)%1-0.5)*2; return 0.105+0.15*Math.pow(x,1.7); }; const fn=(u,v)=>{ const a=u*TAU, y=v*H(a), k=r+0.16*y; return V(Math.sin(a)*k,y,Math.cos(a)*k); }; slab(h,fn,120,8,0.026,gold,gold,{loop:true});
  [0.006,0.088].forEach(y=>add(h,new T.TorusGeometry(r+0.16*y+0.004,y<0.05?0.021:0.0095,10,72),gold,[0,y,0],[PI/2,0,0])); add(h,new T.SphereGeometry(0.262,32,14,0,TAU,0,PI/2),mat(c.v,{roughness:0.95}),[0,0.02,0],null,[1,0.5,1]);
  for(let i=0;i<n;i++){ const a=i/n*TAU, y=0.255+0.018, k=r+0.16*y; const p=add(h,new T.SphereGeometry(0.031,18,12),mat(c.k,{roughness:0.15}),[Math.sin(a)*k,y,Math.cos(a)*k]); move(g,p,"s",{calm:[0,0.05,1.8,i*1.2],glad:[0.1,0.16,5,i*1.2],sleepy:[0],resting:[0,0.02,1,i]},["kick",0.5,0.7,1,i*0.06]);
    const b=a+PI/n, kb=r+0.16*0.047+0.012; add(h,new T.OctahedronGeometry(0.03,1),mat(i%2?c.k:c.j,{roughness:0.12}),[Math.sin(a)*kb,0.047,Math.cos(a)*kb],[0,a,0],[1.1,1,0.6]); add(h,new T.SphereGeometry(0.017,12,8),mat(i%2?c.j:c.k,{roughness:0.12}),[Math.sin(b)*kb,0.047,Math.cos(b)*kb]); }
  move(g,h,"py",{calm:[0],glad:[0.008,0.006,4.5],sleepy:[0],resting:[0]},["kick",0.14,0.7]); move(g,h,"rz",{calm:[0,0.008,1.3],glad:[0,0.03,4.5],sleepy:[-0.08,0.006,0.7],resting:[-0.02]},["shake",0.12,1,2]); });
def("head","halo","Halo",400,{colors:[["Gold",{a:0xFFE08A,e:0xFFD25A}],["Rose",{a:0xFFB3CD,e:0xFF86B4}],["Lilac",{a:0xD2C0FA,e:0xA98BE8}],["Red",{a:0xF0566B,e:0xC92A45}]],floats:true},(g,K,pill,c)=>{ const d=dome(g,0,0); const p=node(d,[0,0.74,0]); add(p,new T.TorusGeometry(0.27,0.03,16,72),mat(c.a,{roughness:0.3,emissive:c.e,emissiveIntensity:0.55}),null,[PI/2-0.32,0,0.08]);
  move(g,p,"py",{calm:[0,0.025,1.8],glad:[0.04,0.035,4.5],sleepy:[-0.055,0.015,0.7],resting:[-0.02,0.02,1]},["kick",0.16,0.9]); move(g,p,"rz",{calm:[0,0.04,1.1],glad:[0,0.08,3.5],sleepy:[0.2,0.02,0.6],resting:[0.05,0.02,0.8]},["shake",0.3,1.2,2]); move(g,p,"s",{calm:[0],glad:[0.05,0.03,4.5],sleepy:[-0.06],resting:[0]},["kick",0.18,0.8]); });

/* --- face --- */
const frames=[["Plum",{a:0x4A3560}],["Black",{a:0x2A2236}],["Rose",{a:0xF0628F}],["Gold",{a:0xD9A441}],["White",{a:0xFFFFFF}]];
def("face","glasses","Round glasses",0,{colors:frames},(g,K,pill,c)=>{ const m=mat(c.a,{roughness:0.35}); const h=node(g);
  [-1,1].forEach(s=>{ h.add(onFront(new T.Mesh(new T.TorusGeometry(0.115,0.013,10,48),m), s*0.17,-0.16,0.062));
    const l=onFront(new T.Mesh(new T.CircleGeometry(0.113,32),glass(0xDDF1FA,0.22)), s*0.17,-0.16,0.06); l.renderOrder=5; h.add(l); });
  add(h,new T.TorusGeometry(0.066,0.012,8,20,PI),m,[0,-0.175,R+0.068]); temples(h,m,-0.15,0.062); specs(g,h); });
def("face","star","Star sticker",15,{colors:[["Gold",{a:0xFFC233}],["Pink",{a:0xF0628F}],["Lilac",{a:0xA98BE8}],["Sky",{a:0x6FC3EA}]]},(g,K,pill,c)=>{ const s=new T.Shape(), Q=[]; for(let i=0;i<10;i++){ const a=i/10*TAU+PI/2, r=i%2?0.038:0.078; Q.push([Math.cos(a)*r,Math.sin(a)*r]); } const mid=(a,b,k)=>[a[0]+(b[0]-a[0])*k,a[1]+(b[1]-a[1])*k];
  for(let i=0;i<10;i++){ const p=Q[i], a=mid(p,Q[(i+9)%10],0.28), b=mid(p,Q[(i+1)%10],0.28); if(i) s.lineTo(a[0],a[1]); else s.moveTo(a[0],a[1]); s.quadraticCurveTo(p[0],p[1],b[0],b[1]); }
  const h=new T.Group(), k=node(h,[0,0,0.006],[0,0,0.2]); add(k,extr(s,0.01,0.006,2,5),mat(c.a,{roughness:0.5})); onFront(h,-0.335,0.015,0.004); g.add(h); move(g,k,"rz",{calm:[0,0.05,1.2],glad:[0,0.2,4],sleepy:[-0.1],resting:[0]},["spin",TAU,1.0]); move(g,k,"s",{calm:[0],glad:[0.08,0.08,5],sleepy:[0],resting:[0]},["kick",0.4,0.8]); });
def("face","heartcheeks","Heart cheeks",35,{covers:["blush"],hides:["blush"],colors:[["Pink",{a:0xFF6F9F}],["Red",{a:0xE8415A}],["Lilac",{a:0xB08FEA}],["Peach",{a:0xFF9D7E}]]},(g,K,pill,c)=>{
  [-1,1].forEach(s=>{ const w=new T.Group(), k=node(w); add(k,HEART,mat(c.a,{roughness:0.5}),null,null,[0.42,0.42,0.3]); onFront(w,s*0.3,-0.3,0); g.add(w); move(g,k,"s",{calm:[0,0.03,1.6],glad:[0.12,0.12,6],sleepy:[-0.08],resting:[0]},["kick",0.5,0.6]); }); });
/* the pixel glasses: 24 by 5 blocks, glints as in the picture, bent round the face */
def("face","shades","Pixel glasses",70,{covers:["eyes","blush"],colors:[["Black",{a:0x1A1622,b:0xFFFFFF}],["Pink",{a:0xE0487F,b:0xFFE3EC}],["Violet",{a:0x5B3F8C,b:0xE3D7FA}]]},(g,K,pill,c)=>{ const h=node(g); const m=mat(c.a,{roughness:0.45}), w=mat(c.b,{roughness:0.4,emissive:c.b,emissiveIntensity:0.25}); const cell=0.0365, rr=R+0.055, y0=-0.075;
  const ROWS=["########################",".#o########..#o#o######.","..#o######....#o#o####..","...#o####......#o#o##...","....####........####...."];
  /* the arms are the top row carried on round the side, coming in to rest on the pill */
  const ARM=9, wide=24+ARM*2, at=(i,j)=>{ const row=ROWS[j]; if(row===undefined||i<0||i>=wide) return "."; const k=i-ARM; return k>=0&&k<24?row[k]:(j===0?"#":"."); };
  /* only the faces that can be seen, so the blocks read as one object */
  const build=(want)=>{ const pos=[]; const p=(i,j,z)=>{ const k=i-ARM-12, over=Math.max(0,Math.abs(k)-12), az=k*cell/rr, q=rr+z-0.03*Math.min(1,over/8); return [Math.sin(az)*q,y0+0.5*cell-j*cell,Math.cos(az)*q]; }; const quad=(a,b,c,d)=>pos.push(...a,...b,...c,...a,...c,...d); const D=0.017;
    for(let j=0;j<5;j++) for(let i=0;i<wide;i++){ const c0=at(i,j); if(c0==="."||(c0==="o")!==want) continue; const z=want?D+0.002:D; const a=p(i,j,z),b=p(i,j+1,z),c1=p(i+1,j+1,z),d=p(i+1,j,z),A=p(i,j,-D),B=p(i,j+1,-D),C1=p(i+1,j+1,-D),E=p(i+1,j,-D); quad(a,b,c1,d); quad(E,C1,B,A); if(at(i-1,j)===".") quad(A,B,b,a); if(at(i+1,j)===".") quad(d,c1,C1,E); if(at(i,j-1)===".") quad(A,a,d,E); if(at(i,j+1)===".") quad(b,B,C1,c1); }
    const geo=new T.BufferGeometry(); geo.setAttribute("position",new T.Float32BufferAttribute(pos,3)); geo.computeVertexNormals(); return geo; };
  add(h,build(false),m); add(h,build(true),w).userData.noOutline=true;
  move(g,h,"py",{calm:[0],glad:[0.006,0.005,5],sleepy:[-0.03,0.004,0.7],resting:[-0.008]},["drop",0.15,1.2]); move(g,h,"rx",{calm:[0],glad:[0],sleepy:[0.03],resting:[0]}); });
def("face","heartglasses","Heart glasses",110,{colors:[["Rose",{a:0xF0628F,l:0xFF9DBE}],["Red",{a:0xD8354B,l:0xF58B98}],["Black",{a:0x2A2236,l:0xB79CEB}],["White",{a:0xFFFFFF,l:0xFF9DBE}]]},(g,K,pill,c)=>{ const h=node(g); const fr=mat(c.a,{roughness:0.35});
  const rim=heartPath(0.92); rim.holes.push(heartPath(0.7)); const rg=extr(rim,0.016,0.005,2,20);
  const lg=new T.ShapeGeometry(heartPath(0.72),20);
  [-1,1].forEach(s=>{ const e=new T.Group(); add(e,rg,fr); const l=add(e,lg,glass(c.l,0.42)); l.renderOrder=5; onFront(e,s*0.175,-0.16,0.06); h.add(e); });
  add(h,sweepGeo(path([[-0.05,-0.135,R+0.062],[0,-0.128,R+0.07],[0.05,-0.135,R+0.062]]),{n:10,m:10,rx:()=>0.012}),fr); temples(h,fr,-0.13,0.058,0.62); specs(g,h); });
def("face","monocle","Monocle",230,{colors:[["Gold",{a:0xF2C46B}],["Silver",{a:0xDAD8E8}],["Rose gold",{a:0xF2B5A7}]]},(g,K,pill,c)=>{ const gold=metal(c.a,{roughness:0.25,metalness:0.22}); const h=node(g);
  h.add(onFront(new T.Mesh(new T.TorusGeometry(0.118,0.014,10,48),gold),0.17,-0.16,0.062));
  const l=onFront(new T.Mesh(new T.CircleGeometry(0.116,32),glass(0xDDF1FA,0.22)),0.17,-0.16,0.06); l.renderOrder=5; h.add(l);
  const cp=node(g,[0.305,-0.17,0.5]); const cv=path([[0,0,0],[0.125,-0.08,-0.12],[0.18,-0.19,-0.26],[0.195,-0.23,-0.4]]), r=rig(cp,cv,3); flex(cp,sweepGeo(cv,{n:60,m:8,rx:()=>0.0075,wob:u=>0.45*Math.sin(u*150)}),gold,r); add(g,new T.SphereGeometry(0.022,14,10),gold,[0.5,-0.4,0.1]);
  move(g,h,"py",{calm:[0],glad:[0.01,0.005,5],sleepy:[-0.03],resting:[0]},["shake",0.045,0.8,2]); move(g,r.J[1],"rz",{calm:[0,0.03,1.4],glad:[0,0.06,4],sleepy:[0,0.01,0.7],resting:[0,0.02,1]},["shake",0.12,1,3]); });

/* --- neck (the curve under the smile) --- */
const bows=[["Navy",{a:0x3F4A80,b:0x2B2748,k:0x5A66A6}],["Berry",{a:0xE0487F,b:0xA9275C,k:0xEE6A9A}],["Black",{a:0x3A3148,b:0x211B2C,k:0x51465F}],["White",{a:0xFFFFFF,b:0xE3D6E6,k:0xFFF3F8}],["Lilac",{a:0xB79CEB,b:0x8464C4,k:0xCDB9F4}]];
def("neck","bowtie","Bow tie",0,{colors:bows},(g,K,pill,c)=>{ const y=-0.52; const b=bow(g,c,{size:0.56,wrap:0.4,tip:0.03,tails:0.27}); b.position.set(0,y,pillR(y)+0.052); b.rotation.x=0.14; b.userData.finish(g,0.02); bowMotion(g,b,0.28); });
def("neck","scarf","Scarf",20,{colors:[["Sky",{a:0x5BB7CC,b:0xFFFFFF}],["Red",{a:0xD8404F,b:0xFFFFFF}],["Lilac",{a:0xA58BDE,b:0xF1EAFD}],["Oat",{a:0xE3CBA3,b:0xFFFFFF}],["Black",{a:0x3A3148,b:0xF58BB0}]]},(g,K,pill,c)=>{ const m=mat(c.a,{roughness:0.95}), st=mat(c.b,{roughness:0.95}); const y=-0.54;
  /* two wraps of cloth, one laid over the other */
  const ring=(yy,off,h,t,tilt,ph)=>{ const pts=[]; for(let i=0;i<48;i++){ const a=i/48*TAU; const y1=yy+tilt*Math.cos(a+ph)+0.006*Math.sin(a*5+ph), r=pillR(y1)+off; pts.push(V(Math.sin(a)*r,y1,Math.cos(a)*r)); } const cv=new T.CatmullRomCurve3(pts,true,"centripetal"); cv.arcLengthDivisions=240;
    add(g,sweepGeo(cv,{n:96,m:20,rx:()=>h,ry:()=>t,F:V(0,0,1),cap0:false,cap1:false,wob:(u,th)=>0.05*Math.sin(th*4+u*TAU*3)}),m); };
  ring(y-0.045,0.03,0.062,0.046,0.012,0.4); ring(y+0.035,0.045,0.058,0.046,-0.016,-0.3);
  const az=-0.42, kr=pillR(y)+0.075, kx=Math.sin(az)*kr, kz=Math.cos(az)*kr; add(g,sweepGeo(path([[kx-0.012,y+0.075,kz-0.012],[kx,y,kz+0.03],[kx+0.012,y-0.085,kz-0.005]]),{n:14,m:20,rx:()=>0.068,ry:()=>0.05,e:0.85,wob:(u,th)=>0.05*Math.sin(th*4)}),m);
  /* tails: cloth with stripes and a fringe, free to swing */
  const tail=(x,z,dx,len,w,k)=>{ const tn=node(g,[kx+x,y-0.05,kz+z]); const cv=path([[0,0,0],[dx*0.3,-len*0.35,0.03],[dx*0.7,-len*0.7,0.03],[dx,-len,0.015]]), r=rig(tn,cv,3); const wd=prof([0,w*0.62],[0.3,w*0.95],[1,w]); const bands=[[0,0.58,m],[0.58,0.68,st],[0.68,0.76,m],[0.76,0.86,st],[0.86,1,m]];
    bands.forEach(([u0,u1,mm])=>flex(tn,sweepGeo(cv,{n:40,m:20,u0,u1,rx:wd,ry:()=>0.02,e:0.6,cap0:false,cap1:u1===1,capK:0.4}),mm,r)); const e=cv.getPointAt(1); for(let i=0;i<5;i++){ const f=onTip(r,node(tn),V(e.x+(i-2)*w*0.42,e.y+0.006,e.z)); add(f,sweepGeo(path([[0,0,0],[0.002*(i-2),-0.03,0],[0.004*(i-2),-0.058,0]]),{n:6,m:8,rx:prof([0,0.012],[1,0.0085])}),m); }
    r.J.forEach((j,q)=>{ const f=(q+1)/3; move(g,j,"rz",{calm:[0,0.06*f,1.4,k-q*0.7],glad:[0,0.14*f,4,k-q*0.7],sleepy:[0,0.02*f,0.7,k-q*0.7],resting:[0,0.03*f,1,k-q*0.7]},["shake",0.36*f,1.3,2.5,q*0.05]); move(g,j,"rx",{calm:[0,0.03*f,1.1,k-q*0.7],glad:[-0.05*f,0.06*f,3.5,k-q*0.7],sleepy:[0],resting:[0]},["kick",-0.3*f,0.8]); }); };
  tail(-0.03,0.02,-0.06,0.31,0.07,0); tail(0.045,0.045,0.09,0.22,0.064,1.2); });
def("neck","pearls","Pearls",60,{colors:[["White",{a:0xFFF6EE,k:0xF0628F}],["Pink",{a:0xFFD3E1,k:0xFFFFFF}],["Black",{a:0x4A3F5C,k:0xE23B4E}],["Lilac",{a:0xDCCFF8,k:0x8464C4}]]},(g,K,pill,c)=>{ const h=node(g,[0,-0.5,0],[0.2,0,0]); const m=mat(c.a,{roughness:0.18,metalness:0.15}); const n=28, r=pillR(-0.53)+0.022;
  for(let i=0;i<n;i++){ const a=i/n*TAU; add(h,new T.SphereGeometry(0.0315,16,12),m,[Math.sin(a)*r,-0.03,Math.cos(a)*r]); }
  const p=node(h,[0,-0.045,r+0.018]); add(p,HEART,mat(c.k,{roughness:0.3}),[0,-0.05,0],null,0.42); move(g,p,"rz",{calm:[0,0.12,1.8],glad:[0,0.32,5],sleepy:[0,0.04,0.7],resting:[0,0.06,1]},["shake",0.8,1.3,3]); });
def("neck","bell","Bell collar",75,{colors:[["Red",{a:0xE5475F,k:0xF2C46B}],["Pink",{a:0xF58BB0,k:0xF2C46B}],["Black",{a:0x3A3148,k:0xF2C46B}],["Sky",{a:0x6FB9E0,k:0xDAD8E8}],["Lilac",{a:0xA58BDE,k:0xDAD8E8}]]},(g,K,pill,c)=>{ const y=-0.55; add(g,new T.TorusGeometry(pillR(y)+0.008,0.03,12,72),mat(c.a,{roughness:0.6}),[0,y,0],[PI/2,0,0],[1,1,1.25]);
  const b=node(g,[0,y-0.03,pillR(y)+0.045]); const gold=metal(c.k,{roughness:0.25,metalness:0.22}), dark=mat(0x6A4E1E,{roughness:0.6});
  add(b,new T.SphereGeometry(0.07,28,20),gold,[0,-0.069,0]); add(b,new T.TorusGeometry(0.0705,0.0085,8,40),gold,[0,-0.066,0],[PI/2,0,0]); add(b,new T.TorusGeometry(0.02,0.007,8,16),gold,[0,0.012,0]);
  add(b,sweepGeo(path([[-0.042,-0.093,0.058],[0,-0.1,0.07],[0.042,-0.093,0.058]]),{n:12,m:8,rx:()=>0.0075}),dark); add(b,new T.SphereGeometry(0.0145,12,8),dark,[0,-0.09,0.069]);
  move(g,b,"rz",{calm:[0,0.1,2.2],glad:[0,0.3,6],sleepy:[0,0.03,0.7],resting:[0,0.05,1]},["shake",0.5,1.4,4]); });
def("neck","tie","Necktie",130,{colors:[["Plum",{a:0x6B4CA3,b:0x8C6FC4,w:0xD5E2F7}],["Berry",{a:0xD8407A,b:0xF58BB0,w:0xFFFFFF}],["Navy",{a:0x3F4A80,b:0x7D8BCB,w:0xFFFFFF}],["Black",{a:0x3A3148,b:0x5A4E6C,w:0xF3E9F5}]]},(g,K,pill,c)=>{ const m=mat(c.a,{roughness:0.6}), m2=mat(c.b,{roughness:0.6}), w=mat(c.w,{roughness:0.6}); const y=-0.5, z=pillR(y)+0.024;
  const tn=node(g,[0,y-0.04,z]); const cv=path([[0,0,0],[0,-0.1,0.012],[0,-0.22,-0.008],[0,-0.345,-0.055]]), r=rig(tn,cv,3); const wd=prof([0,0.03],[0.72,0.075],[1,0.001]); const nn=8; for(let i=0;i<nn;i++) flex(tn,sweepGeo(cv,{n:48,m:16,u0:i/nn,u1:(i+1)/nn,rx:u=>u>0.72?0.075*Math.max(0.03,(1-u)/0.28):wd(u),ry:()=>0.014,e:0.7,cap0:false,cap1:i===nn-1,capK:0.2}),(i===2||i===4||i===6)?m2:m,r);
  add(g,sweepGeo(path([[0,y-0.066,z+0.01],[0,y-0.02,z+0.018],[0,y+0.016,z+0.008]]),{n:10,m:18,rx:prof([0,0.031],[1,0.052]),ry:()=>0.026,e:0.7,capK:0.5}),m);
  [-1,1].forEach(sd=>{ const s=new T.Shape(); s.moveTo(0,0); s.lineTo(sd*0.17,0.02); s.lineTo(sd*0.12,-0.1); s.lineTo(0,0); add(g,extr(s,0.01,0.007,2),w,[sd*0.03,y+0.025,z+0.004],[0.1,sd*0.36,0]); });
  r.J.forEach((j,q)=>{ const f=(q+1)/3; move(g,j,"rz",{calm:[0,0.035*f,1.3,-q*0.6],glad:[0,0.1*f,4.5,-q*0.6],sleepy:[0,0.012*f,0.7],resting:[0,0.02*f,0.9]},["shake",0.3*f,1.2,2.5]); move(g,j,"rx",{calm:[0],glad:[-0.03],sleepy:[0],resting:[0]},["kick",-0.34*f,0.7]); }); });
/* stethoscope: one earpiece in Piru's ear, the other hanging loose, the tube round under the chin to a chest piece held over the heart side */
def("neck","stethoscope","Stethoscope",150,{colors:[["Pink",{a:0xF58BB0,m:0xE4E1EE,d:0xFFFFFF,t:0xF9C6D6}],["Black",{a:0x3A3148,m:0xDAD8E8,d:0xFFFFFF,t:0x5A4E6C}],["Teal",{a:0x3E9DB0,m:0xE4E1EE,d:0xFFFFFF,t:0xA8DDE6}],["Lilac",{a:0xA58BDE,m:0xE4E1EE,d:0xFFFFFF,t:0xDCCFF8}]]},(g,K,pill,c)=>{ const tube=mat(c.a,{roughness:0.45}), mt=metal(c.m,{roughness:0.22,metalness:0.2}), tip=mat(c.t,{roughness:0.8}), dia=mat(c.d,{roughness:0.35});
  const on=(az,y,off)=>{ const r=pillR(y)+off; return [Math.sin(az)*r,y,Math.cos(az)*r]; };
  /* where the two ear tubes join */ const J=on(-0.98,-0.5,0.045);
  /* worn side: up behind the cheek and into the side of the head */
  add(g,sweepGeo(path([J,on(-1.12,-0.36,0.075),on(-1.36,-0.18,0.085),on(-1.56,-0.03,0.075),on(-1.62,0.045,0.03)]),{n:40,m:12,rx:prof([0,0.02],[0.2,0.015],[1,0.015])}),mt); const et=add(g,ripple(new T.SphereGeometry(0.043,20,14),v=>{ v.x*=1.15; }),tip,on(-1.62,0.05,0.008));
  /* loose side: springs outward and hangs its own earpiece */
  const lo=node(g,J); const cv=path([[0,0,0],[-0.075,0.045,0.03],[-0.165,0.03,0.045],[-0.215,-0.06,0.05],[-0.2,-0.15,0.05]]), r=rig(lo,cv,3); flex(lo,sweepGeo(cv,{n:40,m:12,rx:prof([0,0.02],[0.2,0.015],[1,0.015])}),mt,r); const lt=onTip(r,node(lo)); add(lt,new T.SphereGeometry(0.04,20,14),tip,[0.004,-0.02,0]);
  add(g,new T.SphereGeometry(0.034,18,12),tube,J);
  /* the tube, under the chin and up to the chest piece */
  const hx=0.23, hy=-0.565, tn=node(g,J); const P=[J,on(-0.78,-0.62,0.035),on(-0.42,-0.735,0.035),on(0.02,-0.8,0.035),on(0.42,-0.79,0.045),on(0.7,-0.71,0.055)]; const cp=on(Math.asin(hx/pillR(hy)),hy,0.045); P.push([cp[0]+0.085,cp[1]-0.075,cp[2]-0.02]); P.push([cp[0]+0.045,cp[1]-0.04,cp[2]]);
  add(g,sweepGeo(path(P),{n:80,m:14,rx:()=>0.0215}),tube);
  const n=pillNormal(V(cp[0],cp[1],cp[2])).add(V(0,0.12,0.35)).normalize(); const cg=node(g,cp); cg.quaternion.setFromUnitVectors(V(0,0,1),n); const ch=node(cg);
  add(ch,turned([[0,-0.03],[0.05,-0.03],[0.085,-0.016],[0.108,0.0],[0.112,0.018],[0.1,0.03],[0.088,0.031]],52,{n:34}),mt,null,[PI/2,0,0]); add(ch,new T.CylinderGeometry(0.09,0.09,0.01,48),dia,[0,0,0.029],[PI/2,0,0]); add(ch,new T.TorusGeometry(0.1,0.0135,10,52),tube,[0,0,0.028]); add(ch,HEART,mat(c.a,{roughness:0.4}),[0,0,0.036],[0,0,0],[0.34,0.34,0.25]);
  r.J.forEach((j,q)=>move(g,j,"rz",{calm:[0,0.05,1.6,-q*0.6],glad:[0,0.12,5,-q*0.6],sleepy:[0.06,0.015,0.7],resting:[0,0.03,1,-q*0.6]},["shake",0.3,1.3,3,q*0.04]));
  /* it listens: the chest piece beats like a heart */ move(g,ch,"s",{calm:[0,0.05,2.4,0,"flick"],glad:[0.02,0.06,6],sleepy:[0,0.03,1.1,0,"flick"],resting:[0,0.04,1.6,0,"flick"]},["kick",0.22,0.6]); });

/* --- back (shows at the sides from the front) --- */
def("back","angel","Angel wings",120,{colors:[["White",{a:0xFFFFFF,b:0xCDB9CF,k:0xF0628F}],["Pink",{a:0xFFD3E1,b:0xF09BB8,k:0xFFFFFF}],["Black",{a:0x4A3F5C,b:0x2A2236,k:0xE23B4E}],["Lilac",{a:0xE0D5FA,b:0xA98BE8,k:0xF0628F}]]},(g,K,pill,c)=>{ const back=wingPair(g,()=>{ const w=wing(c); w.scale.setScalar(1.75); return w; },-0.07,0.16,{calm:[0,0.16,2.6,0],glad:[0.14,0.22,8,0.08],sleepy:[0.3,0.04,0.9,-0.32],resting:[0.18,0.06,1.2,-0.14]});
  add(back,HEART,mat(c.k,{roughness:0.35}),[0,0,-0.03],[0,PI,0],0.8); });
def("back","bat","Bat wings",180,{colors:[["Plum",{a:0x5B3F8C,b:0x7D5EB5,k:0xF0628F}],["Black",{a:0x3A3148,b:0x5A4E6C,k:0xE23B4E}],["Berry",{a:0xB5366B,b:0xE0709B,k:0xFFD3E1}]]},(g,K,pill,c)=>{ const m=mat(c.a,{roughness:0.6}), bn=mat(c.b,{roughness:0.5}); const G=extr(batShape(),0.016,0.006,2,14);
  const back=wingPair(g,()=>{ const w=new T.Group(); add(w,G,m); /* fingers of the wing */ [[[0,0.1,0],[0.28,0.315,0],[0.62,0.365,0]],[[0.2,0.265,0],[0.36,0.2,0],[0.475,0.085,0]],[[0.13,0.21,0],[0.23,0.13,0],[0.305,0.02,0]],[[0.05,0.15,0],[0.105,0.06,0],[0.14,-0.05,0]]].forEach((p,i)=>add(w,sweepGeo(path(p),{n:16,m:8,rx:prof([0,i?0.012:0.019],[1,0.007]),ry:prof([0,0.024],[1,0.016])}),bn)); w.scale.setScalar(1.6); return w; },-0.1,0.18,{calm:[0,0.15,3.2,0],glad:[0.16,0.22,9,0.05],sleepy:[0.42,0.03,0.8,-0.42],resting:[0.24,0.05,1.1,-0.18]});
  /* a cut stone in a setting holds them together */ add(back,ripple(new T.SphereGeometry(0.1,28,18),v=>{ v.x*=0.98; v.y*=1.32; v.z*=0.42; const k=Math.abs(v.x)/0.098+Math.abs(v.y)/0.132; if(k>1e-6){ const e=Math.hypot(v.x/0.098,v.y/0.132)/k; v.x*=0.35+0.65*e; v.y*=0.35+0.65*e; } }),bn,[0,0.05,-0.035]);
  const st=node(back,[0,0.05,-0.075]); add(st,new T.OctahedronGeometry(0.062,0),flat(c.k,{roughness:0.15}),null,null,[0.95,1.35,0.6]); move(g,st,"s",{calm:[0,0.03,1.6],glad:[0.06,0.08,6],sleepy:[-0.05],resting:[0]},["kick",0.3,0.7]); });
def("back","fairy","Fairy wings",245,{colors:[["Lilac",{a:0xD9C8FF,b:0xBFEFFF,k:0xA98BE8,e:0xBFA8FF,f:0xFFFFFF}],["Rose",{a:0xFFC6DA,b:0xFFE6C9,k:0xEE7FA6,e:0xFFA8C6,f:0xFFFFFF}],["Mint",{a:0xBFF2DC,b:0xCFEBFF,k:0x5FBF9C,e:0x9BE8CC,f:0xFFFFFF}]]},(g,K,pill,c)=>{ const m1=glass(c.a,0.6), m2=glass(c.b,0.6), rim=mat(c.k,{roughness:0.4}); [m1,m2].forEach(m=>{ m.emissive=new T.Color(c.e); m.emissiveIntensity=0.18; });
  const back=wingPair(g,()=>{ const w=new T.Group();
    [[0.34,0.17,0.5,m1],[0.22,0.12,-0.45,m2]].forEach(([rx,ry,turn,m])=>{ const p=node(w,null,[0,0,turn]); const pts=[]; for(let i=0;i<=40;i++){ const a=PI+i/40*TAU, x=1+Math.cos(a); pts.push([x*rx,Math.sin(a)*ry*1.12*Math.pow(x/2,0.55),0]); } /* narrow at the root */ const sh=new T.Shape(pts.map(q=>new T.Vector2(q[0],q[1]))); const l=add(p,new T.ShapeGeometry(sh),m); l.renderOrder=5; add(p,sweepGeo(path(pts),{n:70,m:8,rx:()=>0.0095,cap0:false,cap1:false}),rim); [0.3,-0.3].forEach(k=>add(p,sweepGeo(path([[0.02,0,0],[rx*0.8,ry*k*0.8,0],[rx*1.55,ry*k*1.7,0]]),{n:14,m:6,rx:prof([0,0.007],[1,0.003])}),rim)); }); w.scale.setScalar(1.3); return w; },0.02,0.14,{calm:[0,0.14,7,0],glad:[0.12,0.2,16,0.1],sleepy:[0.35,0.03,0.9,-0.2],resting:[0.2,0.05,1.6,-0.08]});
  /* a little flower where the four wings meet */ const fl=node(back,[0,0,-0.045]), pm=mat(c.f,{roughness:0.6}); for(let k=0;k<5;k++){ const a=k/5*TAU+PI/2; add(fl,ripple(new T.SphereGeometry(0.046,18,12),v=>{ v.x*=1.2; v.z*=0.5; }),pm,[Math.cos(a)*0.06,Math.sin(a)*0.06,0],[0,0,a],1.15); } add(fl,new T.SphereGeometry(0.04,16,12),mat(0xFFD86B,{roughness:0.7}),[0,0,-0.02],null,[1,1,0.7]); fl.traverse(x=>{ x.userData.hinged=true; }); /* the wings grow out of it */
  move(g,fl,"rz",{calm:[0,0.1,0.8],glad:[0,0.3,2.6],sleepy:[0,0.03,0.4],resting:[0,0.06,0.6]},["spin",TAU/5,0.9]); move(g,fl,"s",{calm:[0],glad:[0.05,0.05,5],sleepy:[-0.06],resting:[0]},["kick",0.25,0.7]); });
def("back","cape","Cape",300,{colors:[["Crimson",{a:0xC93A6E,b:0xA9275C,i:0xE66E98}],["Black",{a:0x3A3148,b:0x2A2236,i:0xC93A6E}],["Plum",{a:0x5B3F8C,b:0x45306C,i:0x8C6FC4}],["White",{a:0xFFFFFF,b:0xE3D6E6,i:0xFFD3E1}]]},(g,K,pill,c)=>{ const span=1.55, rad=prof([0,0.525],[0.3,0.58],[0.65,0.635],[1,0.69]);
  const fn=(u,v)=>{ const a=PI+(u-0.5)*2*span, w=1-v; const k=rad(w)*(1+0.05*Math.pow(w,1.6)*Math.sin(a*9)); return V(Math.sin(a)*k, 0.04-0.66*w+0.02*w*Math.cos(a*9), Math.cos(a)*k); };
  const cv=path([[0,0.04,0],[0,-0.2,0],[0,-0.42,0],[0,-0.62,0]]); const cn=node(g), r=rig(cn,cv,3); const s=sheetGeo(fn,72,16,0.016,{usV:true}); [s.top,s.bottom].forEach((geo,i)=>{ geo.userData.us=geo.userData.us.map(v=>1-v); flex(cn,geo,mat(i?c.i:c.a,{roughness:0.75}),r); });
  add(g,new T.TorusGeometry(0.522,0.034,10,56,span*2),mat(c.b,{roughness:0.8}),[0,0.04,0],[PI/2,0,-PI/2-span]); [-1,1].forEach(q=>{ const a=PI+q*span; add(g,new T.SphereGeometry(0.052,18,12),mat(c.i,{roughness:0.4}),[Math.sin(a)*0.525,0.04,Math.cos(a)*0.525]); });
  [1,2].forEach(q=>{ move(g,r.J[q],"rx",{calm:[0.015*q,0.014*q,1.2,-q*0.7],glad:[0.05*q,0.03*q,3.6,-q*0.7],sleepy:[0,0.005*q,0.7],resting:[0.005*q,0.008*q,0.9,-q*0.7]},["kick",0.12*q,0.9]); move(g,r.J[q],"ry",{calm:[0,0.02*q,0.9,-q*0.7],glad:[0,0.04*q,2.8,-q*0.7],sleepy:[0],resting:[0,0.01*q,0.8]}); }); });

/* --- tail (curls out to the left, away from the tea cup) --- */
/* up when glad with a quick wag, low and slow when sleepy; the bend travels along it like a real tail */
const wag=(g,r,k)=>r.J.forEach((j,i)=>{ const f=(0.35+i/r.n)*k, o=-i*0.62; move(g,j,"rz",{calm:[0,0.07*f,1.5,o],glad:[i<3?0.03*k:-0.01*k,0.075*f,6.2,o],sleepy:[0.065*k,0.012*f,0.7,o],resting:[0.03*k,i>r.n-3?0.16*f:0.015*f,i>r.n-3?1.7:0.8,o]},["flap",0.06*f,1.3,3,i*0.02]); move(g,j,"ry",{calm:[0,0.05*f,1.0,o],glad:[0.012,0.03*f,4.4,o],sleepy:[0],resting:[0,0.02*f,0.7,o]}); });
def("tail","cattail","Cat tail",50,{colors:furs},(g,K,pill,c)=>{ const piv=node(g,[0,-0.62,-0.4]); const a=c.skin?skinMat(K.top,{roughness:0.5}):mat(c.a,{roughness:0.7}), b=c.skin?skinMat(K.bot,{roughness:0.5}):mat(c.b,{roughness:0.7});
  const cv=path([[0,0.02,0.06],[-0.16,-0.13,-0.06],[-0.42,-0.235,-0.06],[-0.72,-0.2,0.06],[-0.915,0.03,0.18],[-0.965,0.32,0.27],[-0.95,0.58,0.31],[-0.89,0.8,0.33]]), r=rig(piv,cv,9); const rad=()=>0.062;
  flex(piv,sweepGeo(cv,{n:72,m:20,rx:rad,u1:0.8,cap0:false,cap1:false}),a,r); flex(piv,sweepGeo(cv,{n:72,m:20,rx:rad,u0:0.8,cap0:false}),b,r); wag(g,r,1); });
def("tail","deviltail","Devil tail",200,{colors:[["Crimson",{a:0xC93A6E}],["Black",{a:0x3A3148}],["Violet",{a:0x7A55C8}]]},(g,K,pill,c)=>{ const piv=node(g,[0,-0.62,-0.4]); const m=mat(c.a,{roughness:0.4});
  const cv=path([[0,0.02,0.06],[-0.16,-0.13,-0.06],[-0.42,-0.235,-0.06],[-0.71,-0.17,0.06],[-0.9,0.05,0.18],[-0.93,0.3,0.27],[-0.88,0.52,0.31]]), r=rig(piv,cv,9);
  flex(piv,sweepGeo(cv,{n:80,m:16,rx:prof([0,0.032],[0.9,0.028],[1,0.02]),cap0:false}),m,r);
  /* the spade sits on the tail's end and points where the tail points; the tube runs up inside it */
  const sp=new T.Shape(); sp.moveTo(0,0.2); sp.lineTo(0.105,-0.03); sp.lineTo(0,0.028); sp.lineTo(-0.105,-0.03); sp.lineTo(0,0.2); const tn=onTip(r,node(piv)), t1=cv.getTangentAt(1); tn.quaternion.setFromUnitVectors(V(0,1,0),t1); add(tn,extr(sp,0.034,0.006,2),m,[0,-0.045,0]);
  wag(g,r,1.1); });

/* --- floating --- */
/* music notes as solid shapes */
function noteMesh(kind, m){ const g=new T.Group(); const head=(x)=>add(g,new T.SphereGeometry(0.05,18,12),m,[x,-0.09,0],[0,0,0.45],[1.2,0.85,0.5]); const stem=(x)=>add(g,sweepGeo(path([[x,-0.08,0],[x,0.03,0],[x,0.13,0]]),{n:6,m:8,rx:()=>0.0115}),m);
  if(kind){ head(-0.07); head(0.09); stem(-0.02); stem(0.14); add(g,sweepGeo(path([[-0.02,0.12,0],[0.06,0.135,0],[0.14,0.15,0]]),{n:6,m:12,rx:()=>0.022,ry:()=>0.014,e:0.6}),m); }
  else { head(0); stem(0.05); add(g,sweepGeo(path([[0.05,0.13,0],[0.09,0.075,0],[0.125,0.045,0],[0.115,-0.015,0]]),{n:16,m:10,rx:prof([0,0.024],[0.5,0.018],[1,0.004]),ry:()=>0.012}),m); } return g; }
def("extra","notes","Music notes",45,{floats:true,colors:[["Rose",{a:0xF0628F}],["Lilac",{a:0xA58BDE}],["Sky",{a:0x6FB9E0}],["Black",{a:0x3A3148}]]},(g,K,pill,c)=>{ const m=mat(c.a,{roughness:0.35}); [0,1,0].forEach((k,i)=>{ const p=node(g,[-0.84-[0,0.16,0.03][i],0.4,0.3+[0,0.05,-0.12][i]]); const n=noteMesh(k,m); n.scale.setScalar(1.05); p.add(n); const o=i/3*TAU; const all=(a,f,off,w)=>({calm:[0,a,f,off,w],glad:[0,a,f,off,w],sleepy:[0,a,f,off,w],resting:[0,a,f,off,w]});
    move(g,p,"px",all(-0.26,1.88,o,"saw")); move(g,p,"py",all(0.8,1.88,o,"saw")); move(g,n,"vis",all(1,1.88,o,"arch")); move(g,n,"rz",{calm:[0,0.18,2.2,i],glad:[0,0.4,6,i],sleepy:[0.2,0.05,0.8,i],resting:[0,0.1,1.2,i]},["shake",0.6,1,3]); move(g,n,"px",{calm:[0,0.05,1.7,i*2],glad:[0,0.07,4,i*2],sleepy:[0,0.02,0.8,i*2],resting:[0,0.03,1,i*2]}); });
  g.userData.bounds=[-1.25,0.3,-0.7,1.3]; });
def("extra","sparkles","Sparkles",85,{floats:true,colors:[["Gold",{a:0xFFE08A,e:0xFFD25A}],["Pink",{a:0xFFB3CD,e:0xFF86B4}],["Lilac",{a:0xD2C0FA,e:0xA98BE8}],["Ice",{a:0xC8ECFA,e:0x8AD2F0}]]},(g,K,pill,c)=>{ const m=mat(c.a,{roughness:0.3,emissive:c.e,emissiveIntensity:0.6}); /* four-pointed star with hollow sides */
  const geo=new T.OctahedronGeometry(0.11,4); ripple(geo,v=>{ const x=Math.abs(v.x)/0.11,y=Math.abs(v.y)/0.11,z=Math.abs(v.z)/0.11; const l=Math.pow(Math.pow(x,0.55)+Math.pow(y,0.55)+Math.pow(z*2.2,0.55),1/0.55)||1; v.multiplyScalar(1/l); });
  [[-1.0,0.3,0.3,1.25],[0.95,0.22,0.3,0.95],[-1.12,-0.4,0.35,0.8],[0.98,-0.32,0.15,1.1],[1.06,0.62,0.2,0.75]].forEach((p,i)=>{ const s=node(g,[p[0],p[1],p[2]]); const k=add(s,geo,m); k.scale.setScalar(p[3]); const o=i*1.7; move(g,s,"s",{calm:[-0.35,0.35,2.4,o],glad:[0,0.45,6,o],sleepy:[-0.6,0.2,0.9,o],resting:[-0.45,0.25,1.3,o]},["kick",0.7,0.8,1,i*0.08]); move(g,s,"rz",{calm:[0,0.3,0.8,o],glad:[0,0.5,2.4,o],sleepy:[0,0.1,0.4,o],resting:[0,0.15,0.6,o]},["spin",PI/2,0.9,1,i*0.08]); }); });
def("extra","balloon","Heart balloon",160,{floats:true,colors:[["Pink",{a:0xFF6F9F}],["Red",{a:0xE23B4E}],["Lilac",{a:0xB08FEA}],["Sky",{a:0x74C3EE}],["White",{a:0xFFFFFF}]]},(g,K,pill,c)=>{ const piv=node(g,[-0.4,0.0,0.3]); const pink=mat(c.a,{roughness:0.2});
  /* a heart curve filled with air: fullest in the middle, thin at the cleft and the point */
  const hg=(()=>{ const pos=[], idx=[], nt=72, nr=16, H=t=>[Math.pow(Math.sin(t),3), (13*Math.cos(t)-5*Math.cos(2*t)-2*Math.cos(3*t)-Math.cos(4*t))/16], cy=0.02; [1,-1].forEach(sd=>{ const o=pos.length/3; for(let i=0;i<=nr;i++) for(let j=0;j<=nt;j++){ const k=i/nr, q=Math.sin(k*PI/2), t=j/nt*TAU, h=H(t), w=q*q, x=h[0]*w+Math.sin(t)*0.8*(1-w), y=cy+(h[1]-cy)*w+Math.cos(t)*0.8*(1-w); pos.push(x*q*0.235,(cy+(y-cy)*q)*0.235,sd*0.115*Math.cos(k*PI/2)); }
      for(let i=0;i<nr;i++) for(let j=0;j<nt;j++){ const a=o+i*(nt+1)+j, b=a+1, c2=a+nt+1, d2=c2+1; if(sd>0) idx.push(a,b,c2,b,d2,c2); else idx.push(a,c2,b,b,c2,d2); } }); const geo=new T.BufferGeometry(); geo.setAttribute("position",new T.Float32BufferAttribute(pos,3)); geo.setIndex(idx); return weld(geo); })();
  const cv=path([[0,0,0],[-0.2,0.3,0.03],[-0.46,0.64,-0.05],[-0.56,0.855,-0.1]]), r=rig(piv,cv,4); flex(piv,sweepGeo(cv,{n:30,m:6,rx:()=>0.007}),mat(0xB89AA8,{roughness:0.8}),r);
  const b=onTip(r,node(piv)); const hh=node(b); add(hh,hg,pink,[0,0.262,0]); add(hh,new T.ConeGeometry(0.036,0.05,14),pink,[0,0.0,0]);
  const hl=add(hh,new T.SphereGeometry(0.04,14,10),basic(0xFFFFFF,{transparent:true,opacity:0.7}),[-0.105,0.345,0.088],[-0.35,-0.5,0.45],[0.75,1.3,0.25]); hl.userData.noOutline=true;
  r.J.forEach((j,q)=>move(g,j,"rz",{calm:[0,0.025,0.9,-q*0.4],glad:[0,0.05,2.8,-q*0.4],sleepy:[0.035,0.01,0.5,-q*0.4],resting:[0.01,0.015,0.7,-q*0.4]},["shake",0.06,1.5,2,q*0.05])); move(g,hh,"rz",{calm:[0,0.08,1.3,1],glad:[0,0.14,3.2,1],sleepy:[-0.12,0.03,0.6,1],resting:[-0.04,0.04,0.8,1]},["shake",0.3,1.5,2]); move(g,hh,"s",{calm:[0],glad:[0.02,0.03,3.2],sleepy:[-0.05],resting:[0]},["kick",0.12,0.7]); });
def("extra","butterfly","Butterfly",260,{floats:true,colors:[["Lilac",{a:0xC9B3F2,b:0xFF9DBE}],["Sky",{a:0x8CCBF0,b:0xC9B3F2}],["Sunset",{a:0xFFB07A,b:0xFFD86B}],["Night",{a:0x5B4B9A,b:0xD8407A}]]},(g,K,pill,c)=>{ const orb=node(g), up=node(orb,[0,0.8,0]), b=node(up,[0,0,0.92],[0,PI/2,0]); b.scale.setScalar(2.1); const M=(x)=>mat(x,{roughness:0.5,side:T.DoubleSide,emissive:x,emissiveIntensity:0.45}); const wm=M(c.a), wm2=M(c.b), ink=mat(C.ink);
  add(b,new T.CapsuleGeometry(0.012,0.07,6,12),ink,null,[PI/2,0,0]); [-1,1].forEach(s=>add(b,sweepGeo(path([[0,0.005,0.045],[s*0.012,0.02,0.07],[s*0.026,0.024,0.088]]),{n:8,m:6,rx:()=>0.0028}),ink));
  const speed={calm:0.7,glad:0.7,sleepy:0.7,resting:0.7}; const mo={}; MOODS.forEach(m=>mo[m]=[0,1,speed[m],0,"turn"]); move(g,orb,"ry",mo);
  move(g,up,"py",{calm:[0,0.09,1.9],glad:[0.05,0.13,3.4],sleepy:[-0.06,0.04,0.9],resting:[0,0.06,1.2]},["kick",0.25,1]);
  [-1,1].forEach(s=>{ const w=node(b); const k=node(w); k.scale.x=s; add(k,lobe(0.075,0.048,0.5),wm,[0.013,0,0],[PI/2,0,0]); add(k,lobe(0.055,0.038,-0.55),wm2,[0.013,-0.002,0],[PI/2,0,0]); move(g,w,"rz",{calm:[s*0.7,s*0.5,14],glad:[s*0.65,s*0.5,22],sleepy:[s*0.8,s*0.3,5],resting:[s*0.7,s*0.45,9]}); }); g.userData.bounds=[-1.02,0.66,1.02,0.95]; });
