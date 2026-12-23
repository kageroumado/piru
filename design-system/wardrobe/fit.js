
/* ---------- which pieces fit together ---------- */
/* Two pieces clash when they share a seat, are listed in CLASH, or their surfaces cross outside the pill
   in any of six moments of the animation: at rest, two in the middle of a reaction, the far end of a sway, asleep, resting. */
const Fit = (()=>{
  const rc=new T.Raycaster(); const built={}; const memo=new Map();
  const POSES=[[0.6,{calm:1},99],[1.25,{glad:1},0.45],[2.4,{calm:1},99],[4.1,{sleepy:1},99],[3.3,{resting:1},99],[5.2,{glad:1},0.2]];
  /* a piece with styles is tested in every style: it fits only if all of them do */
  function get(id){ if(built[id]) return built[id]; const ds=P[id].styles.map(s=>dress([id],{skin:"classic",backdrop:"mauve",opt:{[id]:{s:s[0]}}})); const ms=[]; ds.forEach(d=>{ d.pill.updateMatrixWorld(true); d.parts[id].traverse(o=>{ if(o.isMesh && o.visible && !o.userData.confetti){ o.material.side=T.DoubleSide; ms.push(o); } }); });
    const it=built[id]={def:P[id], ds, ms, n:ds.length, box:new T.Box3(), at:-1}; pose(it,0); return it; }
  /* one moment of one piece: its triangles in the pill's space, filed in a grid so neighbours are quick to find */
  const CELL=0.08, cellOf=(x,y,z)=>(Math.floor(x/CELL)+64)*16384+(Math.floor(y/CELL)+64)*128+(Math.floor(z/CELL)+64);
  function pose(it,i){ if(it.at===i) return; it.at=i; if(!it.snaps) it.snaps=[]; if(it.snaps[i]){ it.box=it.snaps[i].box; if(i===0) it.ds.forEach(d=>{ d.pose(...POSES[0]); d.pill.updateMatrixWorld(true); }); return; }
    it.ds.forEach(d=>{ d.pose(...POSES[i]); d.pill.updateMatrixWorld(true); }); const tri=[], box=new T.Box3(), v=new T.Vector3();
    it.ms.forEach(m=>{ if(!m.visible) return; const pos=m.geometry.attributes.position, idx=m.geometry.index, n=idx?idx.count:pos.count; for(let k=0;k<n;k++){ v.fromBufferAttribute(pos,idx?idx.getX(k):k).applyMatrix4(m.matrixWorld); tri.push(v.x,v.y,v.z); box.expandByPoint(v); } });
    it.box=box; it.snaps[i]={tri:new Float32Array(tri),box,grid:null}; }
  function gridOf(s){ if(s.grid) return s.grid; const g=new Map(), t=s.tri; for(let f=0;f<t.length;f+=9){ const lo=[0,1,2].map(a=>Math.floor(Math.min(t[f+a],t[f+3+a],t[f+6+a])/CELL)), hi=[0,1,2].map(a=>Math.floor(Math.max(t[f+a],t[f+3+a],t[f+6+a])/CELL));
      for(let x=lo[0];x<=hi[0];x++) for(let y=lo[1];y<=hi[1];y++) for(let z=lo[2];z<=hi[2];z++){ const k=(x+64)*16384+(y+64)*128+z+64; const l=g.get(k); if(l) l.push(f); else g.set(k,[f]); } } return (s.grid=g); }
  const q=new T.Vector3();
  function hit(t,f,ax,ay,az,dx,dy,dz){ const e1x=t[f+3]-t[f],e1y=t[f+4]-t[f+1],e1z=t[f+5]-t[f+2],e2x=t[f+6]-t[f],e2y=t[f+7]-t[f+1],e2z=t[f+8]-t[f+2]; const px=dy*e2z-dz*e2y,py=dz*e2x-dx*e2z,pz=dx*e2y-dy*e2x; const det=e1x*px+e1y*py+e1z*pz; if(Math.abs(det)<1e-12) return -1; const iv=1/det, sx=ax-t[f],sy=ay-t[f+1],sz=az-t[f+2]; const u=(sx*px+sy*py+sz*pz)*iv; if(u<0||u>1) return -1; const qx=sy*e1z-sz*e1y,qy=sz*e1x-sx*e1z,qz=sx*e1y-sy*e1x; const w=(dx*qx+dy*qy+dz*qz)*iv; if(w<0||u+w>1) return -1; const k=(e2x*qx+e2y*qy+e2z*qz)*iv; return k>=0&&k<=1?k:-1; }
  function cross(A,B,i){ const a=A.snaps[i].tri, bs=B.snaps[i], b=bs.tri, g=gridOf(bs), bb=bs.box; let n=0, at=null; const all=a.length/9, step=Math.max(1,Math.floor(all/9000));
    for(let f=0;f<a.length;f+=9*step) for(let k=0;k<3;k++){ const o=f+k*3, o2=f+((k+1)%3)*3; const x0=Math.min(a[o],a[o2]),x1=Math.max(a[o],a[o2]),y0=Math.min(a[o+1],a[o2+1]),y1=Math.max(a[o+1],a[o2+1]),z0=Math.min(a[o+2],a[o2+2]),z1=Math.max(a[o+2],a[o2+2]);
      if(x1<bb.min.x||x0>bb.max.x||y1<bb.min.y||y0>bb.max.y||z1<bb.min.z||z0>bb.max.z) continue; const dx=a[o2]-a[o],dy=a[o2+1]-a[o+1],dz=a[o2+2]-a[o+2]; let found=false;
      for(let x=Math.floor(x0/CELL);x<=Math.floor(x1/CELL)&&!found;x++) for(let y=Math.floor(y0/CELL);y<=Math.floor(y1/CELL)&&!found;y++) for(let z=Math.floor(z0/CELL);z<=Math.floor(z1/CELL)&&!found;z++){ const l=g.get((x+64)*16384+(y+64)*128+z+64); if(!l) continue;
        for(const h of l){ const d=hit(b,h,a[o],a[o+1],a[o+2],dx,dy,dz); if(d<0) continue; q.set(a[o]+dx*d,a[o+1]+dy*d,a[o+2]+dz*d); if(pillSdf(q)>-0.004){ found=true; n++; if(!at) at=q.clone(); break; } } } }
    return {n,at}; }
  /* where the edges of one snapshot go through another; same = one mesh against itself, neighbours left out */
  function crossSnaps(A,B,same){ const a=A.tri, b=B.tri, g=gridOf(B), bb=B.box; const at=[]; const near=(p,o,h)=>{ for(let k=0;k<3;k++){ const x=a[p]-b[h+k*3],y=a[p+1]-b[h+k*3+1],z=a[p+2]-b[h+k*3+2]; if(x*x+y*y+z*z<o) return true; } return false; };
    for(let f=0;f<a.length;f+=9) for(let k=0;k<3;k++){ const o=f+k*3, o2=f+((k+1)%3)*3; const x0=Math.min(a[o],a[o2]),x1=Math.max(a[o],a[o2]),y0=Math.min(a[o+1],a[o2+1]),y1=Math.max(a[o+1],a[o2+1]),z0=Math.min(a[o+2],a[o2+2]),z1=Math.max(a[o+2],a[o2+2]); if(x1<bb.min.x||x0>bb.max.x||y1<bb.min.y||y0>bb.max.y||z1<bb.min.z||z0>bb.max.z) continue; const dx=a[o2]-a[o],dy=a[o2+1]-a[o+1],dz=a[o2+2]-a[o+2]; let found=false;
      for(let x=Math.floor(x0/CELL);x<=Math.floor(x1/CELL)&&!found;x++) for(let y=Math.floor(y0/CELL);y<=Math.floor(y1/CELL)&&!found;y++) for(let z=Math.floor(z0/CELL);z<=Math.floor(z1/CELL)&&!found;z++){ const l=g.get((x+64)*16384+(y+64)*128+z+64); if(!l) continue; for(const h of l){ if(same&&(near(o,1e-10,h)||near(o2,1e-10,h))) continue; const q2=hit(b,h,a[o],a[o+1],a[o+2],dx,dy,dz); if(q2<0) continue; if(same&&(q2<0.02||q2>0.98)) continue; q.set(a[o]+dx*q2,a[o+1]+dy*q2,a[o+2]+dz*q2); if(!same&&pillSdf(q)<-0.004) continue; found=true; at.push(q.x,q.y,q.z); break; } } }
    return at; }
  /* why two pieces cannot be worn together, or null when they can */
  function why(a,b){ if(a===b) return null; const key=a<b?a+"+"+b:b+"+"+a; if(memo.has(key)) return memo.get(key); let r=null;
    if(P[a].seat===P[b].seat) r={kind:"seat"};
    else if(CLASH.some(c=>(c[0]===a&&c[1]===b)||(c[0]===b&&c[1]===a))) r={kind:"listed"};
    else { const A=get(a), B=get(b); for(let i=0;i<POSES.length && !r;i++){ pose(A,i); pose(B,i); if(!A.box.intersectsBox(B.box)) continue; const x=cross(A,B,i), y=x.n?x:cross(B,A,i); if(x.n+y.n>0){ const q=x.at||y.at; r={kind:"cross", n:x.n||y.n, pose:i, at:[+q.x.toFixed(2),+q.y.toFixed(2),+q.z.toFixed(2)]}; } } }
    memo.set(key,r); return r; }
  return {why, get, pose, rc, POSES, crossSnaps}; })();

/* ---------- a piece against itself and the pill, through every mood and a whole reaction ---------- */
/* Parts that touch at rest are joined on purpose, and stay joined near where they touched. What counts is what the
   motion adds: parts that meet somewhere else, a part folding through itself, or a part that sinks into the pill. */
function reviewMotion(only){ const out=[]; const E=new T.Vector3(), JOIN=0.08;
  const times=[]; for(const m of MOODS) for(let i=0;i<6;i++) times.push([m+" "+(0.37+i*0.83).toFixed(1)+"s",0.37+i*0.83,{[m]:1},99]); for(let i=0;i<12;i++) times.push(["reacting +"+(0.05+i*0.1).toFixed(2)+"s",1.1+i*0.1,{glad:1},0.05+i*0.1]);
  for(const id of only||Object.keys(P)) for(const st of P[id].styles){ const d=dress([id],{skin:"classic",backdrop:"mauve",opt:{[id]:{s:st[0]}}}); const ms=[]; d.parts[id].traverse(o=>{ if(o.isMesh&&o.visible&&!o.userData.confetti) ms.push(o); });
    /* what carries each part: two parts carried by the same node never move against each other */
    const movers=new Set(d.motion.map(l=>l.n)); const carrier=ms.map(m=>{ if(m.userData.flex) return m; let o=m; while(o&&!movers.has(o)) o=o.parent; return o||null; }); const moving=(a,b)=>a===b?!!ms[a].userData.flex:carrier[a]!==carrier[b];
    const shot=()=>{ d.pill.updateMatrixWorld(true); return ms.map(m=>{ const pos=m.geometry.attributes.position, idx=m.geometry.index, n=idx?idx.count:pos.count; const P3=[]; for(let i=0;i<pos.count;i++){ E.fromBufferAttribute(pos,i).applyMatrix4(m.matrixWorld); P3.push(E.x,E.y,E.z); } const tri=new Float32Array(n*3); const box=new T.Box3(); for(let k=0;k<n;k++){ const i=idx?idx.getX(k):k; for(let a=0;a<3;a++) tri[k*3+a]=P3[i*3+a]; E.set(P3[i*3],P3[i*3+1],P3[i*3+2]); box.expandByPoint(E); } return {P3,snap:{tri,box,grid:null},toLocal:m.matrixWorld.clone().invert(),size:Math.cbrt(Math.abs(m.matrixWorld.determinant()))}; }); };
    const meet=(s,a,b)=>{ const A=s[a].snap,B=s[b].snap; if(!A.box.intersectsBox(B.box)) return []; const p=Fit.crossSnaps(A,B,a===b), r=[]; for(let i=0;i<p.length;i+=3) r.push(E.set(p[i],p[i+1],p[i+2]).applyMatrix4(s[a].toLocal).clone()); return r; };
    applyMotion(d.motion.map(l=>({n:l.n,prop:l.prop,moods:{calm:[l.prop==="vis"?1:0]}})),0,{calm:1},99); d.soft.forEach(bend); const rest=shot(); const base=new Map(); for(let a=0;a<ms.length;a++) for(let b=a;b<ms.length;b++) if(moving(a,b)) base.set(a+","+b,meet(rest,a,b));
    const depth=s=>{ const r=[]; for(let i=0;i<s.P3.length;i+=3) r.push(pillSdf({x:s.P3[i],y:s.P3[i+1],z:s.P3[i+2]})); return r; }; const deep=rest.map(depth); const worst=new Map();
    for(const [label,t,w,since] of times){ d.pose(t,w,since); const now=shot(); const say=(k,v)=>{ if(!worst.has(k)||worst.get(k)[0]<v) worst.set(k,[v,label]); };
      for(let a=0;a<ms.length;a++){ for(let b=a;b<ms.length;b++){ if(!moving(a,b)||now[a].size<0.02||now[b].size<0.02||ms[a].userData.hinged||ms[b].userData.hinged) continue; /* hinged: its edge turns inside what holds it */ const was=base.get(a+","+b), p=meet(now,a,b); const oneBend=a!==b&&ms[a].userData.flex&&ms[b].userData.flex&&ms[a].userData.flex.r===ms[b].userData.flex.r; /* bands and linings of one bending part */
          if(a===b||oneBend){ if(p.length>was.length*1.5+(oneBend?40:6)) say(oneBend?"parts "+a+" and "+b+" fold through each other":"part "+a+" folds through itself",p.length); continue; }
          let far=0; const k=now[a].size; for(const x of p){ let near=9; for(const y of was.length?was:[p[0]]) near=Math.min(near,x.distanceTo(y)*k); far=Math.max(far,near); } /* parts apart at rest: how wide the place where they now cross is */ if(far>JOIN) say("parts "+a+" and "+b+" meet",+Math.min(far,1).toFixed(2)); }
        const dd=depth(now[a]); let sunk=0; dd.forEach((v,i)=>{ if(deep[a][i]>0.06 && v<-0.012) sunk=Math.max(sunk,-v); }); if(sunk) say("part "+a+" sinks into the pill",+sunk.toFixed(3)); } }
    worst.forEach(([v,label],k)=>out.push({id:id+(st[0]?"/"+st[0]:""),what:k,size:v,when:label})); }
  return out; }
