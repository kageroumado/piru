// The geometry the wardrobe is built from: vectors and matrices, a scene of nodes, curves, and the
// meshes core.js and pieces.js make (spheres, tori, lathes, extruded shapes, tubes).
//
// Every builder makes its vertices and triangles in the same order, with the same arithmetic, as
// three.js r149 (MIT, © 2010–2023 three.js authors), and shapes are cut into triangles by a port of
// earcut 2.2.4 (ISC, © 2016 Mapbox). Change an operation's order only on purpose: the exported
// wardrobe.bin is compared byte for byte, and a reordered sum moves a float32 by one ulp.
// Positions and normals are stored as float32 at the moment each builder writes them, as three does,
// so every later step reads the rounded value.

export const FrontSide = 0;
export const DoubleSide = 2;
const clamp = (value, min, max) => Math.max(min, Math.min(max, value));

/* ---------- vectors, rotations, matrices ---------- */

export class Vector2 {
  constructor(x = 0, y = 0) { this.x = x; this.y = y; }
  get isVector2() { return true; }
  set(x, y) { this.x = x; this.y = y; return this; }
  clone() { return new Vector2(this.x, this.y); }
  copy(v) { this.x = v.x; this.y = v.y; return this; }
  add(v) { this.x += v.x; this.y += v.y; return this; }
  sub(v) { this.x -= v.x; this.y -= v.y; return this; }
  multiplyScalar(s) { this.x *= s; this.y *= s; return this; }
  equals(v) { return v.x === this.x && v.y === this.y; }
}

export class Vector3 {
  constructor(x = 0, y = 0, z = 0) { this.x = x; this.y = y; this.z = z; }
  get isVector3() { return true; }
  set(x, y, z) { if (z === undefined) z = this.z; this.x = x; this.y = y; this.z = z; return this; }
  setScalar(s) { this.x = s; this.y = s; this.z = s; return this; }
  getComponent(i) { if (i === 0) return this.x; if (i === 1) return this.y; if (i === 2) return this.z; throw new Error('index is out of range: ' + i); }
  clone() { return new Vector3(this.x, this.y, this.z); }
  copy(v) { this.x = v.x; this.y = v.y; this.z = v.z; return this; }
  add(v) { this.x += v.x; this.y += v.y; this.z += v.z; return this; }
  addVectors(a, b) { this.x = a.x + b.x; this.y = a.y + b.y; this.z = a.z + b.z; return this; }
  addScaledVector(v, s) { this.x += v.x * s; this.y += v.y * s; this.z += v.z * s; return this; }
  sub(v) { this.x -= v.x; this.y -= v.y; this.z -= v.z; return this; }
  subVectors(a, b) { this.x = a.x - b.x; this.y = a.y - b.y; this.z = a.z - b.z; return this; }
  multiplyScalar(s) { this.x *= s; this.y *= s; this.z *= s; return this; }
  divideScalar(s) { return this.multiplyScalar(1 / s); }
  negate() { this.x = -this.x; this.y = -this.y; this.z = -this.z; return this; }
  min(v) { this.x = Math.min(this.x, v.x); this.y = Math.min(this.y, v.y); this.z = Math.min(this.z, v.z); return this; }
  max(v) { this.x = Math.max(this.x, v.x); this.y = Math.max(this.y, v.y); this.z = Math.max(this.z, v.z); return this; }
  dot(v) { return this.x * v.x + this.y * v.y + this.z * v.z; }
  lengthSq() { return this.x * this.x + this.y * this.y + this.z * this.z; }
  length() { return Math.sqrt(this.x * this.x + this.y * this.y + this.z * this.z); }
  normalize() { return this.divideScalar(this.length() || 1); }
  lerp(v, t) { this.x += (v.x - this.x) * t; this.y += (v.y - this.y) * t; this.z += (v.z - this.z) * t; return this; }
  cross(v) { return this.crossVectors(this, v); }
  crossVectors(a, b) {
    const ax = a.x, ay = a.y, az = a.z, bx = b.x, by = b.y, bz = b.z;
    this.x = ay * bz - az * by; this.y = az * bx - ax * bz; this.z = ax * by - ay * bx; return this;
  }
  distanceToSquared(v) { const dx = this.x - v.x, dy = this.y - v.y, dz = this.z - v.z; return dx * dx + dy * dy + dz * dz; }
  distanceTo(v) { return Math.sqrt(this.distanceToSquared(v)); }
  fromArray(a, at = 0) { this.x = a[at]; this.y = a[at + 1]; this.z = a[at + 2]; return this; }
  fromBufferAttribute(attribute, i) { this.x = attribute.getX(i); this.y = attribute.getY(i); this.z = attribute.getZ(i); return this; }
  applyMatrix3(m) {
    const x = this.x, y = this.y, z = this.z, e = m.elements;
    this.x = e[0] * x + e[3] * y + e[6] * z; this.y = e[1] * x + e[4] * y + e[7] * z; this.z = e[2] * x + e[5] * y + e[8] * z; return this;
  }
  applyNormalMatrix(m) { return this.applyMatrix3(m).normalize(); }
  applyMatrix4(m) {
    const x = this.x, y = this.y, z = this.z, e = m.elements;
    const w = 1 / (e[3] * x + e[7] * y + e[11] * z + e[15]);
    this.x = (e[0] * x + e[4] * y + e[8] * z + e[12]) * w;
    this.y = (e[1] * x + e[5] * y + e[9] * z + e[13]) * w;
    this.z = (e[2] * x + e[6] * y + e[10] * z + e[14]) * w;
    return this;
  }
  applyQuaternion(q) {
    const x = this.x, y = this.y, z = this.z, qx = q.x, qy = q.y, qz = q.z, qw = q.w;
    const ix = qw * x + qy * z - qz * y, iy = qw * y + qz * x - qx * z, iz = qw * z + qx * y - qy * x, iw = -qx * x - qy * y - qz * z;
    this.x = ix * qw + iw * -qx + iy * -qz - iz * -qy;
    this.y = iy * qw + iw * -qy + iz * -qx - ix * -qz;
    this.z = iz * qw + iw * -qz + ix * -qy - iy * -qx;
    return this;
  }
  /* a direction through an affine matrix, normalized */
  transformDirection(m) {
    const x = this.x, y = this.y, z = this.z, e = m.elements;
    this.x = e[0] * x + e[4] * y + e[8] * z; this.y = e[1] * x + e[5] * y + e[9] * z; this.z = e[2] * x + e[6] * y + e[10] * z;
    return this.normalize();
  }
}

/* A rotation. Object3D keeps it and its Euler angles in step through the change callbacks. */
export class Quaternion {
  constructor(x = 0, y = 0, z = 0, w = 1) { this._x = x; this._y = y; this._z = z; this._w = w; }
  get x() { return this._x; } set x(v) { this._x = v; this._onChangeCallback(); }
  get y() { return this._y; } set y(v) { this._y = v; this._onChangeCallback(); }
  get z() { return this._z; } set z(v) { this._z = v; this._onChangeCallback(); }
  get w() { return this._w; } set w(v) { this._w = v; this._onChangeCallback(); }
  set(x, y, z, w) { this._x = x; this._y = y; this._z = z; this._w = w; this._onChangeCallback(); return this; }
  copy(q) { this._x = q.x; this._y = q.y; this._z = q.z; this._w = q.w; this._onChangeCallback(); return this; }
  setFromEuler(euler, update) {
    const x = euler._x, y = euler._y, z = euler._z, order = euler._order;
    const c1 = Math.cos(x / 2), c2 = Math.cos(y / 2), c3 = Math.cos(z / 2), s1 = Math.sin(x / 2), s2 = Math.sin(y / 2), s3 = Math.sin(z / 2);
    if (order === 'XYZ') {
      this._x = s1 * c2 * c3 + c1 * s2 * s3; this._y = c1 * s2 * c3 - s1 * c2 * s3; this._z = c1 * c2 * s3 + s1 * s2 * c3; this._w = c1 * c2 * c3 - s1 * s2 * s3;
    } else if (order === 'YXZ') {
      this._x = s1 * c2 * c3 + c1 * s2 * s3; this._y = c1 * s2 * c3 - s1 * c2 * s3; this._z = c1 * c2 * s3 - s1 * s2 * c3; this._w = c1 * c2 * c3 + s1 * s2 * s3;
    } else throw new Error('rotation order ' + order + ' is not supported');
    if (update !== false) this._onChangeCallback();
    return this;
  }
  /* from the upper 3x3 of m, which must be a pure rotation */
  setFromRotationMatrix(m) {
    const te = m.elements, m11 = te[0], m12 = te[4], m13 = te[8], m21 = te[1], m22 = te[5], m23 = te[9], m31 = te[2], m32 = te[6], m33 = te[10];
    const trace = m11 + m22 + m33;
    if (trace > 0) {
      const s = 0.5 / Math.sqrt(trace + 1.0);
      this._w = 0.25 / s; this._x = (m32 - m23) * s; this._y = (m13 - m31) * s; this._z = (m21 - m12) * s;
    } else if (m11 > m22 && m11 > m33) {
      const s = 2.0 * Math.sqrt(1.0 + m11 - m22 - m33);
      this._w = (m32 - m23) / s; this._x = 0.25 * s; this._y = (m12 + m21) / s; this._z = (m13 + m31) / s;
    } else if (m22 > m33) {
      const s = 2.0 * Math.sqrt(1.0 + m22 - m11 - m33);
      this._w = (m13 - m31) / s; this._x = (m12 + m21) / s; this._y = 0.25 * s; this._z = (m23 + m32) / s;
    } else {
      const s = 2.0 * Math.sqrt(1.0 + m33 - m11 - m22);
      this._w = (m21 - m12) / s; this._x = (m13 + m31) / s; this._y = (m23 + m32) / s; this._z = 0.25 * s;
    }
    this._onChangeCallback();
    return this;
  }
  /* the turn that takes one unit vector onto another */
  setFromUnitVectors(from, to) {
    let r = from.dot(to) + 1;
    if (r < Number.EPSILON) {
      r = 0;
      if (Math.abs(from.x) > Math.abs(from.z)) { this._x = -from.y; this._y = from.x; this._z = 0; this._w = r; }
      else { this._x = 0; this._y = -from.z; this._z = from.y; this._w = r; }
    } else {
      this._x = from.y * to.z - from.z * to.y; this._y = from.z * to.x - from.x * to.z; this._z = from.x * to.y - from.y * to.x; this._w = r;
    }
    return this.normalize();
  }
  length() { return Math.sqrt(this._x * this._x + this._y * this._y + this._z * this._z + this._w * this._w); }
  normalize() {
    let l = this.length();
    if (l === 0) { this._x = 0; this._y = 0; this._z = 0; this._w = 1; }
    else { l = 1 / l; this._x = this._x * l; this._y = this._y * l; this._z = this._z * l; this._w = this._w * l; }
    this._onChangeCallback();
    return this;
  }
  _onChange(callback) { this._onChangeCallback = callback; return this; }
  _onChangeCallback() {}
}

export class Euler {
  constructor(x = 0, y = 0, z = 0, order = 'XYZ') { this._x = x; this._y = y; this._z = z; this._order = order; }
  get x() { return this._x; } set x(v) { this._x = v; this._onChangeCallback(); }
  get y() { return this._y; } set y(v) { this._y = v; this._onChangeCallback(); }
  get z() { return this._z; } set z(v) { this._z = v; this._onChangeCallback(); }
  get order() { return this._order; } set order(v) { this._order = v; this._onChangeCallback(); }
  set(x, y, z, order = this._order) { this._x = x; this._y = y; this._z = z; this._order = order; this._onChangeCallback(); return this; }
  setFromRotationMatrix(m, order = this._order, update = true) {
    const te = m.elements, m11 = te[0], m12 = te[4], m13 = te[8], m21 = te[1], m22 = te[5], m23 = te[9], m31 = te[2], m32 = te[6], m33 = te[10];
    if (order === 'XYZ') {
      this._y = Math.asin(clamp(m13, -1, 1));
      if (Math.abs(m13) < 0.9999999) { this._x = Math.atan2(-m23, m33); this._z = Math.atan2(-m12, m11); }
      else { this._x = Math.atan2(m32, m22); this._z = 0; }
    } else if (order === 'YXZ') {
      this._x = Math.asin(-clamp(m23, -1, 1));
      if (Math.abs(m23) < 0.9999999) { this._y = Math.atan2(m13, m33); this._z = Math.atan2(m21, m22); }
      else { this._y = Math.atan2(-m31, m11); this._z = 0; }
    } else throw new Error('rotation order ' + order + ' is not supported');
    this._order = order;
    if (update === true) this._onChangeCallback();
    return this;
  }
  setFromQuaternion(q, order, update) { return this.setFromRotationMatrix(_rotation.makeRotationFromQuaternion(q), order, update); }
  _onChange(callback) { this._onChangeCallback = callback; return this; }
  _onChangeCallback() {}
}

/* 3x3, column-major: only for carrying normals through a transform */
class Matrix3 {
  constructor() { this.elements = [1, 0, 0, 0, 1, 0, 0, 0, 1]; }
  set(n11, n12, n13, n21, n22, n23, n31, n32, n33) {
    const te = this.elements;
    te[0] = n11; te[1] = n21; te[2] = n31; te[3] = n12; te[4] = n22; te[5] = n32; te[6] = n13; te[7] = n23; te[8] = n33;
    return this;
  }
  invert() {
    const te = this.elements, n11 = te[0], n21 = te[1], n31 = te[2], n12 = te[3], n22 = te[4], n32 = te[5], n13 = te[6], n23 = te[7], n33 = te[8];
    const t11 = n33 * n22 - n32 * n23, t12 = n32 * n13 - n33 * n12, t13 = n23 * n12 - n22 * n13, det = n11 * t11 + n21 * t12 + n31 * t13;
    if (det === 0) return this.set(0, 0, 0, 0, 0, 0, 0, 0, 0);
    const k = 1 / det;
    te[0] = t11 * k; te[1] = (n31 * n23 - n33 * n21) * k; te[2] = (n32 * n21 - n31 * n22) * k;
    te[3] = t12 * k; te[4] = (n33 * n11 - n31 * n13) * k; te[5] = (n31 * n12 - n32 * n11) * k;
    te[6] = t13 * k; te[7] = (n21 * n13 - n23 * n11) * k; te[8] = (n22 * n11 - n21 * n12) * k;
    return this;
  }
  transpose() { const m = this.elements; let t; t = m[1]; m[1] = m[3]; m[3] = t; t = m[2]; m[2] = m[6]; m[6] = t; t = m[5]; m[5] = m[7]; m[7] = t; return this; }
  /* the inverse transpose of m's upper 3x3 */
  getNormalMatrix(m) { const e = m.elements; return this.set(e[0], e[4], e[8], e[1], e[5], e[9], e[2], e[6], e[10]).invert().transpose(); }
}

/* 4x4, column-major */
export class Matrix4 {
  constructor() { this.elements = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]; }
  set(n11, n12, n13, n14, n21, n22, n23, n24, n31, n32, n33, n34, n41, n42, n43, n44) {
    const te = this.elements;
    te[0] = n11; te[4] = n12; te[8] = n13; te[12] = n14;
    te[1] = n21; te[5] = n22; te[9] = n23; te[13] = n24;
    te[2] = n31; te[6] = n32; te[10] = n33; te[14] = n34;
    te[3] = n41; te[7] = n42; te[11] = n43; te[15] = n44;
    return this;
  }
  clone() { const m = new Matrix4(); m.elements = this.elements.slice(); return m; }
  copy(m) { const te = this.elements, me = m.elements; for (let i = 0; i < 16; i++) te[i] = me[i]; return this; }
  makeBasis(x, y, z) { return this.set(x.x, y.x, z.x, 0, x.y, y.y, z.y, 0, x.z, y.z, z.z, 0, 0, 0, 0, 1); }
  makeTranslation(x, y, z) { return this.set(1, 0, 0, x, 0, 1, 0, y, 0, 0, 1, z, 0, 0, 0, 1); }
  makeScale(x, y, z) { return this.set(x, 0, 0, 0, 0, y, 0, 0, 0, 0, z, 0, 0, 0, 0, 1); }
  makeRotationZ(theta) { const c = Math.cos(theta), s = Math.sin(theta); return this.set(c, -s, 0, 0, s, c, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1); }
  makeRotationAxis(axis, angle) {
    const c = Math.cos(angle), s = Math.sin(angle), t = 1 - c, x = axis.x, y = axis.y, z = axis.z, tx = t * x, ty = t * y;
    return this.set(tx * x + c, tx * y - s * z, tx * z + s * y, 0, tx * y + s * z, ty * y + c, ty * z - s * x, 0, tx * z - s * y, ty * z + s * x, t * z * z + c, 0, 0, 0, 0, 1);
  }
  makeRotationFromQuaternion(q) { return this.compose(_zero, q, _one); }
  multiply(m) { return this.multiplyMatrices(this, m); }
  multiplyMatrices(a, b) {
    const ae = a.elements, be = b.elements, te = this.elements;
    const a11 = ae[0], a12 = ae[4], a13 = ae[8], a14 = ae[12], a21 = ae[1], a22 = ae[5], a23 = ae[9], a24 = ae[13];
    const a31 = ae[2], a32 = ae[6], a33 = ae[10], a34 = ae[14], a41 = ae[3], a42 = ae[7], a43 = ae[11], a44 = ae[15];
    const b11 = be[0], b12 = be[4], b13 = be[8], b14 = be[12], b21 = be[1], b22 = be[5], b23 = be[9], b24 = be[13];
    const b31 = be[2], b32 = be[6], b33 = be[10], b34 = be[14], b41 = be[3], b42 = be[7], b43 = be[11], b44 = be[15];
    te[0] = a11 * b11 + a12 * b21 + a13 * b31 + a14 * b41; te[4] = a11 * b12 + a12 * b22 + a13 * b32 + a14 * b42;
    te[8] = a11 * b13 + a12 * b23 + a13 * b33 + a14 * b43; te[12] = a11 * b14 + a12 * b24 + a13 * b34 + a14 * b44;
    te[1] = a21 * b11 + a22 * b21 + a23 * b31 + a24 * b41; te[5] = a21 * b12 + a22 * b22 + a23 * b32 + a24 * b42;
    te[9] = a21 * b13 + a22 * b23 + a23 * b33 + a24 * b43; te[13] = a21 * b14 + a22 * b24 + a23 * b34 + a24 * b44;
    te[2] = a31 * b11 + a32 * b21 + a33 * b31 + a34 * b41; te[6] = a31 * b12 + a32 * b22 + a33 * b32 + a34 * b42;
    te[10] = a31 * b13 + a32 * b23 + a33 * b33 + a34 * b43; te[14] = a31 * b14 + a32 * b24 + a33 * b34 + a34 * b44;
    te[3] = a41 * b11 + a42 * b21 + a43 * b31 + a44 * b41; te[7] = a41 * b12 + a42 * b22 + a43 * b32 + a44 * b42;
    te[11] = a41 * b13 + a42 * b23 + a43 * b33 + a44 * b43; te[15] = a41 * b14 + a42 * b24 + a43 * b34 + a44 * b44;
    return this;
  }
  determinant() {
    const te = this.elements, n11 = te[0], n12 = te[4], n13 = te[8], n14 = te[12], n21 = te[1], n22 = te[5], n23 = te[9], n24 = te[13];
    const n31 = te[2], n32 = te[6], n33 = te[10], n34 = te[14], n41 = te[3], n42 = te[7], n43 = te[11], n44 = te[15];
    return (
      n41 * (+n14 * n23 * n32 - n13 * n24 * n32 - n14 * n22 * n33 + n12 * n24 * n33 + n13 * n22 * n34 - n12 * n23 * n34) +
      n42 * (+n11 * n23 * n34 - n11 * n24 * n33 + n14 * n21 * n33 - n13 * n21 * n34 + n13 * n24 * n31 - n14 * n23 * n31) +
      n43 * (+n11 * n24 * n32 - n11 * n22 * n34 - n14 * n21 * n32 + n12 * n21 * n34 + n14 * n22 * n31 - n12 * n24 * n31) +
      n44 * (-n13 * n22 * n31 - n11 * n23 * n32 + n11 * n22 * n33 + n13 * n21 * n32 - n12 * n21 * n33 + n12 * n23 * n31)
    );
  }
  invert() {
    const te = this.elements, n11 = te[0], n21 = te[1], n31 = te[2], n41 = te[3], n12 = te[4], n22 = te[5], n32 = te[6], n42 = te[7];
    const n13 = te[8], n23 = te[9], n33 = te[10], n43 = te[11], n14 = te[12], n24 = te[13], n34 = te[14], n44 = te[15];
    const t11 = n23 * n34 * n42 - n24 * n33 * n42 + n24 * n32 * n43 - n22 * n34 * n43 - n23 * n32 * n44 + n22 * n33 * n44;
    const t12 = n14 * n33 * n42 - n13 * n34 * n42 - n14 * n32 * n43 + n12 * n34 * n43 + n13 * n32 * n44 - n12 * n33 * n44;
    const t13 = n13 * n24 * n42 - n14 * n23 * n42 + n14 * n22 * n43 - n12 * n24 * n43 - n13 * n22 * n44 + n12 * n23 * n44;
    const t14 = n14 * n23 * n32 - n13 * n24 * n32 - n14 * n22 * n33 + n12 * n24 * n33 + n13 * n22 * n34 - n12 * n23 * n34;
    const det = n11 * t11 + n21 * t12 + n31 * t13 + n41 * t14;
    if (det === 0) return this.set(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0);
    const k = 1 / det;
    te[0] = t11 * k;
    te[1] = (n24 * n33 * n41 - n23 * n34 * n41 - n24 * n31 * n43 + n21 * n34 * n43 + n23 * n31 * n44 - n21 * n33 * n44) * k;
    te[2] = (n22 * n34 * n41 - n24 * n32 * n41 + n24 * n31 * n42 - n21 * n34 * n42 - n22 * n31 * n44 + n21 * n32 * n44) * k;
    te[3] = (n23 * n32 * n41 - n22 * n33 * n41 - n23 * n31 * n42 + n21 * n33 * n42 + n22 * n31 * n43 - n21 * n32 * n43) * k;
    te[4] = t12 * k;
    te[5] = (n13 * n34 * n41 - n14 * n33 * n41 + n14 * n31 * n43 - n11 * n34 * n43 - n13 * n31 * n44 + n11 * n33 * n44) * k;
    te[6] = (n14 * n32 * n41 - n12 * n34 * n41 - n14 * n31 * n42 + n11 * n34 * n42 + n12 * n31 * n44 - n11 * n32 * n44) * k;
    te[7] = (n12 * n33 * n41 - n13 * n32 * n41 + n13 * n31 * n42 - n11 * n33 * n42 - n12 * n31 * n43 + n11 * n32 * n43) * k;
    te[8] = t13 * k;
    te[9] = (n14 * n23 * n41 - n13 * n24 * n41 - n14 * n21 * n43 + n11 * n24 * n43 + n13 * n21 * n44 - n11 * n23 * n44) * k;
    te[10] = (n12 * n24 * n41 - n14 * n22 * n41 + n14 * n21 * n42 - n11 * n24 * n42 - n12 * n21 * n44 + n11 * n22 * n44) * k;
    te[11] = (n13 * n22 * n41 - n12 * n23 * n41 - n13 * n21 * n42 + n11 * n23 * n42 + n12 * n21 * n43 - n11 * n22 * n43) * k;
    te[12] = t14 * k;
    te[13] = (n13 * n24 * n31 - n14 * n23 * n31 + n14 * n21 * n33 - n11 * n24 * n33 - n13 * n21 * n34 + n11 * n23 * n34) * k;
    te[14] = (n14 * n22 * n31 - n12 * n24 * n31 - n14 * n21 * n32 + n11 * n24 * n32 + n12 * n21 * n34 - n11 * n22 * n34) * k;
    te[15] = (n12 * n23 * n31 - n13 * n22 * n31 + n13 * n21 * n32 - n11 * n23 * n32 - n12 * n21 * n33 + n11 * n22 * n33) * k;
    return this;
  }
  compose(position, q, scale) {
    const te = this.elements, x = q._x, y = q._y, z = q._z, w = q._w;
    const x2 = x + x, y2 = y + y, z2 = z + z, xx = x * x2, xy = x * y2, xz = x * z2, yy = y * y2, yz = y * z2, zz = z * z2, wx = w * x2, wy = w * y2, wz = w * z2;
    const sx = scale.x, sy = scale.y, sz = scale.z;
    te[0] = (1 - (yy + zz)) * sx; te[1] = (xy + wz) * sx; te[2] = (xz - wy) * sx; te[3] = 0;
    te[4] = (xy - wz) * sy; te[5] = (1 - (xx + zz)) * sy; te[6] = (yz + wx) * sy; te[7] = 0;
    te[8] = (xz + wy) * sz; te[9] = (yz - wx) * sz; te[10] = (1 - (xx + yy)) * sz; te[11] = 0;
    te[12] = position.x; te[13] = position.y; te[14] = position.z; te[15] = 1;
    return this;
  }
}
const _zero = new Vector3(0, 0, 0), _one = new Vector3(1, 1, 1), _rotation = new Matrix4();

export class Box3 {
  constructor(min = new Vector3(+Infinity, +Infinity, +Infinity), max = new Vector3(-Infinity, -Infinity, -Infinity)) { this.min = min; this.max = max; }
  copy(box) { this.min.copy(box.min); this.max.copy(box.max); return this; }
  makeEmpty() { this.min.x = this.min.y = this.min.z = +Infinity; this.max.x = this.max.y = this.max.z = -Infinity; return this; }
  isEmpty() { return this.max.x < this.min.x || this.max.y < this.min.y || this.max.z < this.min.z; }
  setFromBufferAttribute(attribute) {
    let minX = +Infinity, minY = +Infinity, minZ = +Infinity, maxX = -Infinity, maxY = -Infinity, maxZ = -Infinity;
    for (let i = 0; i < attribute.count; i++) {
      const x = attribute.getX(i), y = attribute.getY(i), z = attribute.getZ(i);
      if (x < minX) minX = x; if (y < minY) minY = y; if (z < minZ) minZ = z;
      if (x > maxX) maxX = x; if (y > maxY) maxY = y; if (z > maxZ) maxZ = z;
    }
    this.min.set(minX, minY, minZ); this.max.set(maxX, maxY, maxZ);
    return this;
  }
  expandByPoint(p) { this.min.min(p); this.max.max(p); return this; }
  union(box) { this.min.min(box.min); this.max.max(box.max); return this; }
  intersectsBox(box) {
    return !(box.max.x < this.min.x || box.min.x > this.max.x || box.max.y < this.min.y || box.min.y > this.max.y || box.max.z < this.min.z || box.min.z > this.max.z);
  }
  getCenter(target) { return this.isEmpty() ? target.set(0, 0, 0) : target.addVectors(this.min, this.max).multiplyScalar(0.5); }
  /* the box around the eight corners carried through m */
  applyMatrix4(m) {
    if (this.isEmpty()) return this;
    const lo = this.min, hi = this.max, corners = [[lo, lo, lo], [lo, lo, hi], [lo, hi, lo], [lo, hi, hi], [hi, lo, lo], [hi, lo, hi], [hi, hi, lo], [hi, hi, hi]];
    const points = corners.map(([a, b, c]) => new Vector3(a.x, b.y, c.z).applyMatrix4(m));
    this.makeEmpty(); points.forEach((p) => this.expandByPoint(p));
    return this;
  }
}

/* Colors are three numbers 0..1 kept as given: nothing here converts between color spaces but convertSRGBToLinear. */
export class Color {
  constructor(r, g, b) { this.r = 1; this.g = 1; this.b = 1; if (g === undefined && b === undefined) this.set(r); else this.setRGB(r, g, b); }
  get isColor() { return true; }
  set(value) { if (value && value.isColor) this.copy(value); else if (typeof value === 'number') this.setHex(value); return this; }
  setHex(hex) { hex = Math.floor(hex); this.r = ((hex >> 16) & 255) / 255; this.g = ((hex >> 8) & 255) / 255; this.b = (hex & 255) / 255; return this; }
  setRGB(r, g, b) { this.r = r; this.g = g; this.b = b; return this; }
  copy(c) { this.r = c.r; this.g = c.g; this.b = c.b; return this; }
  convertSRGBToLinear() { const f = (c) => (c < 0.04045 ? c * 0.0773993808 : Math.pow(c * 0.9478672986 + 0.0521327014, 2.4)); this.r = f(this.r); this.g = f(this.g); this.b = f(this.b); return this; }
  getHex() { return (clamp(this.r * 255, 0, 255) << 16) ^ (clamp(this.g * 255, 0, 255) << 8) ^ (clamp(this.b * 255, 0, 255) << 0); }
}

/* ---------- materials: what a surface is made of, as data for the export ---------- */

class Material {
  constructor(kind, defaults, values) {
    this[kind] = true;
    Object.assign(this, { side: FrontSide, opacity: 1, transparent: false, depthWrite: true, userData: {} }, defaults);
    for (const key in values) {
      const value = values[key];
      if (!(key in this)) throw new Error(`a ${kind.slice(2)} has no '${key}'`);
      if (this[key] && this[key].isColor) this[key].set(value); else this[key] = value;
    }
  }
}
export class MeshStandardMaterial extends Material {
  constructor(values) { super('isMeshStandardMaterial', { color: new Color(0xffffff), roughness: 1, metalness: 0, emissive: new Color(0x000000), emissiveIntensity: 1, flatShading: false }, values); }
}
export class MeshBasicMaterial extends Material {
  constructor(values) { super('isMeshBasicMaterial', { color: new Color(0xffffff) }, values); }
}

/* ---------- buffers and geometry ---------- */

export class BufferAttribute {
  constructor(array, itemSize) { this.array = array; this.itemSize = itemSize; this.count = array.length / itemSize; }
  getX(i) { return this.array[i * this.itemSize]; }
  getY(i) { return this.array[i * this.itemSize + 1]; }
  getZ(i) { return this.array[i * this.itemSize + 2]; }
  setXYZ(i, x, y, z) { i *= this.itemSize; this.array[i] = x; this.array[i + 1] = y; this.array[i + 2] = z; return this; }
  set needsUpdate(_) {}
  applyMatrix4(m) { for (let i = 0; i < this.count; i++) { _v.fromBufferAttribute(this, i).applyMatrix4(m); this.setXYZ(i, _v.x, _v.y, _v.z); } return this; }
  applyNormalMatrix(m) { for (let i = 0; i < this.count; i++) { _v.fromBufferAttribute(this, i).applyNormalMatrix(m); this.setXYZ(i, _v.x, _v.y, _v.z); } return this; }
}
export class Float32BufferAttribute extends BufferAttribute {
  constructor(array, itemSize) { super(new Float32Array(array), itemSize); }
}
const _v = new Vector3();

export class BufferGeometry {
  constructor() { this.index = null; this.attributes = {}; this.boundingBox = null; this.boundingSphere = null; this.userData = {}; }
  setIndex(index) { this.index = Array.isArray(index) ? new BufferAttribute(Uint32Array.from(index), 1) : index; return this; }
  getAttribute(name) { return this.attributes[name]; }
  setAttribute(name, attribute) { this.attributes[name] = attribute; return this; }
  applyMatrix4(m) {
    const { position, normal } = this.attributes;
    if (position) position.applyMatrix4(m);
    if (normal) normal.applyNormalMatrix(new Matrix3().getNormalMatrix(m));
    if (this.boundingBox !== null) this.computeBoundingBox();
    return this;
  }
  translate(x, y, z) { return this.applyMatrix4(new Matrix4().makeTranslation(x, y, z)); }
  scale(x, y, z) { return this.applyMatrix4(new Matrix4().makeScale(x, y, z)); }
  rotateZ(angle) { return this.applyMatrix4(new Matrix4().makeRotationZ(angle)); }
  center() { this.computeBoundingBox(); const c = this.boundingBox.getCenter(new Vector3()).negate(); return this.translate(c.x, c.y, c.z); }
  computeBoundingBox() { if (this.boundingBox === null) this.boundingBox = new Box3(); this.boundingBox.setFromBufferAttribute(this.attributes.position); }
  /* each vertex gets the sum of its triangles' unnormalized face normals, then is normalized */
  computeVertexNormals() {
    const index = this.index, position = this.attributes.position;
    let normal = this.attributes.normal;
    if (normal === undefined) { normal = new BufferAttribute(new Float32Array(position.count * 3), 3); this.setAttribute('normal', normal); }
    else for (let i = 0; i < normal.count; i++) normal.setXYZ(i, 0, 0, 0);
    const pA = new Vector3(), pB = new Vector3(), pC = new Vector3(), nA = new Vector3(), nB = new Vector3(), nC = new Vector3(), cb = new Vector3(), ab = new Vector3();
    if (index) {
      for (let i = 0; i < index.count; i += 3) {
        const vA = index.getX(i), vB = index.getX(i + 1), vC = index.getX(i + 2);
        pA.fromBufferAttribute(position, vA); pB.fromBufferAttribute(position, vB); pC.fromBufferAttribute(position, vC);
        cb.subVectors(pC, pB); ab.subVectors(pA, pB); cb.cross(ab);
        nA.fromBufferAttribute(normal, vA); nB.fromBufferAttribute(normal, vB); nC.fromBufferAttribute(normal, vC);
        nA.add(cb); nB.add(cb); nC.add(cb);
        normal.setXYZ(vA, nA.x, nA.y, nA.z); normal.setXYZ(vB, nB.x, nB.y, nB.z); normal.setXYZ(vC, nC.x, nC.y, nC.z);
      }
    } else {
      for (let i = 0; i < position.count; i += 3) {
        pA.fromBufferAttribute(position, i); pB.fromBufferAttribute(position, i + 1); pC.fromBufferAttribute(position, i + 2);
        cb.subVectors(pC, pB); ab.subVectors(pA, pB); cb.cross(ab);
        normal.setXYZ(i, cb.x, cb.y, cb.z); normal.setXYZ(i + 1, cb.x, cb.y, cb.z); normal.setXYZ(i + 2, cb.x, cb.y, cb.z);
      }
    }
    this.normalizeNormals();
  }
  normalizeNormals() { const n = this.attributes.normal; for (let i = 0; i < n.count; i++) { _v.fromBufferAttribute(n, i).normalize(); n.setXYZ(i, _v.x, _v.y, _v.z); } }
  /* three corners per triangle, nothing shared */
  toNonIndexed() {
    if (this.index === null) return this;
    const indices = this.index.array, out = new BufferGeometry();
    for (const name in this.attributes) {
      const { array, itemSize } = this.attributes[name], flat = new array.constructor(indices.length * itemSize);
      for (let i = 0, k = 0; i < indices.length; i++) for (let j = 0; j < itemSize; j++) flat[k++] = array[indices[i] * itemSize + j];
      out.setAttribute(name, new BufferAttribute(flat, itemSize));
    }
    return out;
  }
}

/* builds a geometry from plain arrays: positions, normals (or none, to compute them), and triangles (or none) */
function geometryOf(vertices, normals, indices) {
  const g = new BufferGeometry();
  if (indices) g.setIndex(indices);
  g.setAttribute('position', new Float32BufferAttribute(vertices, 3));
  if (normals) g.setAttribute('normal', new Float32BufferAttribute(normals, 3));
  return g;
}

/* ---------- the scene: nodes with a place, a turn and a size ---------- */

export class Object3D {
  constructor() {
    this.name = ''; this.parent = null; this.children = []; this.visible = true; this.renderOrder = 0; this.frustumCulled = true; this.userData = {};
    const position = new Vector3(), rotation = new Euler(), quaternion = new Quaternion(), scale = new Vector3(1, 1, 1);
    rotation._onChange(() => quaternion.setFromEuler(rotation, false));
    quaternion._onChange(() => rotation.setFromQuaternion(quaternion, undefined, false));
    Object.defineProperties(this, { position: { value: position, enumerable: true }, rotation: { value: rotation, enumerable: true }, quaternion: { value: quaternion, enumerable: true }, scale: { value: scale, enumerable: true } });
    this.matrix = new Matrix4(); this.matrixWorld = new Matrix4(); this.matrixWorldNeedsUpdate = false;
  }
  get isObject3D() { return true; }
  add(...objects) {
    for (const o of objects) { if (o === this) continue; if (o.parent !== null) o.parent.remove(o); o.parent = this; this.children.push(o); }
    return this;
  }
  remove(o) { const i = this.children.indexOf(o); if (i !== -1) { o.parent = null; this.children.splice(i, 1); } return this; }
  traverse(fn) { fn(this); const c = this.children; for (let i = 0, l = c.length; i < l; i++) c[i].traverse(fn); }
  updateMatrix() { this.matrix.compose(this.position, this.quaternion, this.scale); this.matrixWorldNeedsUpdate = true; }
  updateMatrixWorld(force) {
    this.updateMatrix();
    if (this.matrixWorldNeedsUpdate || force) {
      if (this.parent === null) this.matrixWorld.copy(this.matrix); else this.matrixWorld.multiplyMatrices(this.parent.matrixWorld, this.matrix);
      this.matrixWorldNeedsUpdate = false; force = true;
    }
    for (const c of this.children) c.updateMatrixWorld(force);
  }
}
export class Group extends Object3D {
  get isGroup() { return true; }
}
export class Mesh extends Object3D {
  constructor(geometry = new BufferGeometry(), material = new MeshBasicMaterial()) { super(); this.geometry = geometry; this.material = material; }
  get isMesh() { return true; }
}

/* ---------- curves ---------- */

/* A curve is getPoint(t) for t in 0..1; the ...At forms take u, a share of the curve's length. */
class Curve {
  constructor() { this.arcLengthDivisions = 200; }
  getPointAt(u, target) { return this.getPoint(this.getUtoTmapping(u), target); }
  getPoints(divisions = 5) { const out = []; for (let d = 0; d <= divisions; d++) out.push(this.getPoint(d / divisions)); return out; }
  getSpacedPoints(divisions = 5) { const out = []; for (let d = 0; d <= divisions; d++) out.push(this.getPointAt(d / divisions)); return out; }
  /* the length up to each of divisions + 1 evenly spaced t, measured along chords */
  getLengths(divisions = this.arcLengthDivisions) {
    if (this.cacheArcLengths && this.cacheArcLengths.length === divisions + 1) return this.cacheArcLengths;
    const cache = [0]; let last = this.getPoint(0), sum = 0;
    for (let p = 1; p <= divisions; p++) { const current = this.getPoint(p / divisions); sum += current.distanceTo(last); cache.push(sum); last = current; }
    return (this.cacheArcLengths = cache);
  }
  getUtoTmapping(u) {
    const lengths = this.getLengths(), il = lengths.length, target = u * lengths[il - 1];
    let low = 0, high = il - 1;
    while (low <= high) {
      const i = Math.floor(low + (high - low) / 2), cmp = lengths[i] - target;
      if (cmp < 0) low = i + 1; else if (cmp > 0) high = i - 1; else { high = i; break; }
    }
    const i = high;
    if (lengths[i] === target) return i / (il - 1);
    const before = lengths[i], after = lengths[i + 1];
    return (i + (target - before) / (after - before)) / (il - 1);
  }
  getTangent(t, target) {
    const delta = 0.0001; let t1 = t - delta, t2 = t + delta;
    if (t1 < 0) t1 = 0; if (t2 > 1) t2 = 1;
    const p1 = this.getPoint(t1), p2 = this.getPoint(t2), tangent = target || (p1.isVector2 ? new Vector2() : new Vector3());
    return tangent.copy(p2).sub(p1).normalize();
  }
  getTangentAt(u, target) { return this.getTangent(this.getUtoTmapping(u), target); }
  /* parallel-transport frames along the curve, for a tube */
  computeFrenetFrames(segments) {
    const normal = new Vector3(), tangents = [], normals = [], binormals = [], vec = new Vector3(), mat = new Matrix4();
    for (let i = 0; i <= segments; i++) tangents[i] = this.getTangentAt(i / segments, new Vector3());
    normals[0] = new Vector3(); binormals[0] = new Vector3();
    let min = Number.MAX_VALUE; const tx = Math.abs(tangents[0].x), ty = Math.abs(tangents[0].y), tz = Math.abs(tangents[0].z);
    if (tx <= min) { min = tx; normal.set(1, 0, 0); }
    if (ty <= min) { min = ty; normal.set(0, 1, 0); }
    if (tz <= min) normal.set(0, 0, 1);
    vec.crossVectors(tangents[0], normal).normalize();
    normals[0].crossVectors(tangents[0], vec); binormals[0].crossVectors(tangents[0], normals[0]);
    for (let i = 1; i <= segments; i++) {
      normals[i] = normals[i - 1].clone(); binormals[i] = binormals[i - 1].clone();
      vec.crossVectors(tangents[i - 1], tangents[i]);
      if (vec.length() > Number.EPSILON) { vec.normalize(); normals[i].applyMatrix4(mat.makeRotationAxis(vec, Math.acos(clamp(tangents[i - 1].dot(tangents[i]), -1, 1)))); }
      binormals[i].crossVectors(tangents[i], normals[i]);
    }
    return { tangents, normals, binormals };
  }
}

/* Through every point; centripetal, so it neither loops nor cusps where points crowd. */
export class CatmullRomCurve3 extends Curve {
  constructor(points = [], closed = false, curveType = 'centripetal') {
    super();
    if (curveType !== 'centripetal') throw new Error('only centripetal curves are supported');
    this.points = points; this.closed = closed;
  }
  getPoint(t, target = new Vector3()) {
    const points = this.points, l = points.length, p = (l - (this.closed ? 0 : 1)) * t;
    let at = Math.floor(p), weight = p - at;
    if (this.closed) at += at > 0 ? 0 : (Math.floor(Math.abs(at) / l) + 1) * l;
    else if (weight === 0 && at === l - 1) { at = l - 2; weight = 1; }
    const p0 = this.closed || at > 0 ? points[(at - 1) % l] : _end.subVectors(points[0], points[1]).add(points[0]);
    const p1 = points[at % l], p2 = points[(at + 1) % l];
    const p3 = this.closed || at + 2 < l ? points[(at + 2) % l] : _end.subVectors(points[l - 1], points[l - 2]).add(points[l - 1]);
    let dt0 = Math.pow(p0.distanceToSquared(p1), 0.25), dt1 = Math.pow(p1.distanceToSquared(p2), 0.25), dt2 = Math.pow(p2.distanceToSquared(p3), 0.25);
    if (dt1 < 1e-4) dt1 = 1.0; if (dt0 < 1e-4) dt0 = dt1; if (dt2 < 1e-4) dt2 = dt1;
    return target.set(cubic(p0.x, p1.x, p2.x, p3.x, dt0, dt1, dt2, weight), cubic(p0.y, p1.y, p2.y, p3.y, dt0, dt1, dt2, weight), cubic(p0.z, p1.z, p2.z, p3.z, dt0, dt1, dt2, weight));
  }
}
const _end = new Vector3();
/* one coordinate of the nonuniform Catmull–Rom segment from x1 to x2, at s */
function cubic(x0, x1, x2, x3, dt0, dt1, dt2, s) {
  let t1 = (x1 - x0) / dt0 - (x2 - x0) / (dt0 + dt1) + (x2 - x1) / dt1;
  let t2 = (x2 - x1) / dt1 - (x3 - x1) / (dt1 + dt2) + (x3 - x2) / dt2;
  t1 *= dt1; t2 *= dt1;
  const c0 = x1, c1 = t1, c2 = -3 * x1 + 3 * x2 - 2 * t1 - t2, c3 = 2 * x1 - 2 * x2 + t1 + t2;
  const s2 = s * s, s3 = s2 * s;
  return c0 + c1 * s + c2 * s2 + c3 * s3;
}

/* the flat pieces of an outline */
class LineCurve extends Curve {
  constructor(v1, v2) { super(); this.v1 = v1; this.v2 = v2; }
  getPoint(t, target = new Vector2()) { return t === 1 ? target.copy(this.v2) : target.copy(this.v2).sub(this.v1).multiplyScalar(t).add(this.v1); }
}
class QuadraticBezierCurve extends Curve {
  constructor(v0, v1, v2) { super(); this.v0 = v0; this.v1 = v1; this.v2 = v2; }
  getPoint(t, target = new Vector2()) {
    const q = (a, b, c) => { const k = 1 - t; return k * k * a + 2 * (1 - t) * t * b + t * t * c; };
    return target.set(q(this.v0.x, this.v1.x, this.v2.x), q(this.v0.y, this.v1.y, this.v2.y));
  }
}
class CubicBezierCurve extends Curve {
  constructor(v0, v1, v2, v3) { super(); this.v0 = v0; this.v1 = v1; this.v2 = v2; this.v3 = v3; }
  getPoint(t, target = new Vector2()) {
    const c = (a, b, d, e) => { const k = 1 - t, m = 1 - t; return k * k * k * a + 3 * m * m * t * b + 3 * (1 - t) * t * t * d + t * t * t * e; };
    return target.set(c(this.v0.x, this.v1.x, this.v2.x, this.v3.x), c(this.v0.y, this.v1.y, this.v2.y, this.v3.y));
  }
}
class EllipseCurve extends Curve {
  constructor(aX, aY, xRadius, yRadius, aStartAngle, aEndAngle, aClockwise = false, aRotation = 0) {
    super(); Object.assign(this, { aX, aY, xRadius, yRadius, aStartAngle, aEndAngle, aClockwise, aRotation });
  }
  getPoint(t, target = new Vector2()) {
    const twoPi = Math.PI * 2; let delta = this.aEndAngle - this.aStartAngle; const same = Math.abs(delta) < Number.EPSILON;
    while (delta < 0) delta += twoPi;
    while (delta > twoPi) delta -= twoPi;
    if (delta < Number.EPSILON) delta = same ? 0 : twoPi;
    if (this.aClockwise === true && !same) delta = delta === twoPi ? -twoPi : delta - twoPi;
    const angle = this.aStartAngle + t * delta;
    let x = this.aX + this.xRadius * Math.cos(angle), y = this.aY + this.yRadius * Math.sin(angle);
    if (this.aRotation !== 0) {
      const cos = Math.cos(this.aRotation), sin = Math.sin(this.aRotation), tx = x - this.aX, ty = y - this.aY;
      x = tx * cos - ty * sin + this.aX; y = tx * sin + ty * cos + this.aY;
    }
    return target.set(x, y);
  }
}

/* A 2D outline drawn pen-style. getPoints samples each curve, dropping a point equal to the one before. */
export class Path {
  constructor(points) { this.curves = []; this.currentPoint = new Vector2(); if (points) this.setFromPoints(points); }
  setFromPoints(points) { this.moveTo(points[0].x, points[0].y); for (let i = 1; i < points.length; i++) this.lineTo(points[i].x, points[i].y); return this; }
  moveTo(x, y) { this.currentPoint.set(x, y); return this; }
  lineTo(x, y) { this.curves.push(new LineCurve(this.currentPoint.clone(), new Vector2(x, y))); this.currentPoint.set(x, y); return this; }
  quadraticCurveTo(cx, cy, x, y) { this.curves.push(new QuadraticBezierCurve(this.currentPoint.clone(), new Vector2(cx, cy), new Vector2(x, y))); this.currentPoint.set(x, y); return this; }
  bezierCurveTo(c1x, c1y, c2x, c2y, x, y) { this.curves.push(new CubicBezierCurve(this.currentPoint.clone(), new Vector2(c1x, c1y), new Vector2(c2x, c2y), new Vector2(x, y))); this.currentPoint.set(x, y); return this; }
  absarc(x, y, radius, start, end, clockwise) { return this.absellipse(x, y, radius, radius, start, end, clockwise); }
  absellipse(x, y, rx, ry, start, end, clockwise, rotation) {
    const curve = new EllipseCurve(x, y, rx, ry, start, end, clockwise, rotation);
    if (this.curves.length > 0) { const first = curve.getPoint(0); if (!first.equals(this.currentPoint)) this.lineTo(first.x, first.y); }
    this.curves.push(curve); this.currentPoint.copy(curve.getPoint(1));
    return this;
  }
  getPoints(divisions = 12) {
    const points = []; let last;
    for (const curve of this.curves) {
      const resolution = curve instanceof EllipseCurve ? divisions * 2 : curve instanceof LineCurve ? 1 : divisions;
      for (const point of curve.getPoints(resolution)) { if (last && last.equals(point)) continue; points.push(point); last = point; }
    }
    return points;
  }
}
/* an outline that may have holes cut in it */
export class Shape extends Path {
  constructor(points) { super(points); this.holes = []; }
  extractPoints(divisions) { return { shape: this.getPoints(divisions), holes: this.holes.map((h) => h.getPoints(divisions)) }; }
}

/* ---------- cutting a flat outline into triangles ---------- */

const area2 = (contour) => { let a = 0.0; for (let p = contour.length - 1, q = 0; q < contour.length; p = q++) a += contour[p].x * contour[q].y - contour[q].x * contour[p].y; return a * 0.5; };
const isClockWise = (pts) => area2(pts) < 0;
/* triangles as index triples into the outline followed by each hole; drops a closing point equal to the first */
function triangulateShape(contour, holes) {
  const flat = [], holeIndices = [], dropEnd = (pts) => { const l = pts.length; if (l > 2 && pts[l - 1].equals(pts[0])) pts.pop(); };
  dropEnd(contour); contour.forEach((p) => flat.push(p.x, p.y));
  let at = contour.length; holes.forEach(dropEnd);
  for (const h of holes) { holeIndices.push(at); at += h.length; h.forEach((p) => flat.push(p.x, p.y)); }
  const t = earcut(flat, holeIndices), faces = [];
  for (let i = 0; i < t.length; i += 3) faces.push(t.slice(i, i + 3));
  return faces;
}

/* earcut: ear clipping over a linked ring, holes bridged into the outline first, and a z-order index
   of the points once there are more than 80 */
function earcut(data, holeIndices) {
  const hasHoles = holeIndices && holeIndices.length, outerLen = hasHoles ? holeIndices[0] * 2 : data.length;
  let outer = linkedList(data, 0, outerLen, true); const triangles = [];
  if (!outer || outer.next === outer.prev) return triangles;
  let minX, minY, invSize;
  if (hasHoles) outer = eliminateHoles(data, holeIndices, outer);
  if (data.length > 80 * 2) {
    let maxX, maxY; minX = maxX = data[0]; minY = maxY = data[1];
    for (let i = 2; i < outerLen; i += 2) { const x = data[i], y = data[i + 1]; if (x < minX) minX = x; if (y < minY) minY = y; if (x > maxX) maxX = x; if (y > maxY) maxY = y; }
    invSize = Math.max(maxX - minX, maxY - minY); invSize = invSize !== 0 ? 32767 / invSize : 0;
  }
  earcutLinked(outer, triangles, minX, minY, invSize, 0);
  return triangles;
}
class EarNode {
  constructor(i, x, y) { this.i = i; this.x = x; this.y = y; this.prev = null; this.next = null; this.z = 0; this.prevZ = null; this.nextZ = null; this.steiner = false; }
}
function linkedList(data, start, end, clockwise) {
  let last, sum = 0;
  for (let i = start, j = end - 2; i < end; i += 2) { sum += (data[j] - data[i]) * (data[i + 1] + data[j + 1]); j = i; }
  if (clockwise === sum > 0) for (let i = start; i < end; i += 2) last = insertNode(i, data[i], data[i + 1], last);
  else for (let i = end - 2; i >= start; i -= 2) last = insertNode(i, data[i], data[i + 1], last);
  if (last && equals(last, last.next)) { removeNode(last); last = last.next; }
  return last;
}
/* drops repeated and collinear points */
function filterPoints(start, end) {
  if (!start) return start;
  if (!end) end = start;
  let p = start, again;
  do {
    again = false;
    if (!p.steiner && (equals(p, p.next) || area(p.prev, p, p.next) === 0)) { removeNode(p); p = end = p.prev; if (p === p.next) break; again = true; }
    else p = p.next;
  } while (again || p !== end);
  return end;
}
function earcutLinked(ear, triangles, minX, minY, invSize, pass) {
  if (!ear) return;
  if (!pass && invSize) indexCurve(ear, minX, minY, invSize);
  let stop = ear;
  while (ear.prev !== ear.next) {
    const prev = ear.prev, next = ear.next;
    if (invSize ? isEarHashed(ear, minX, minY, invSize) : isEar(ear)) {
      triangles.push((prev.i / 2) | 0, (ear.i / 2) | 0, (next.i / 2) | 0);
      removeNode(ear); ear = next.next; stop = next.next;
      continue;
    }
    ear = next;
    if (ear === stop) {
      if (!pass) earcutLinked(filterPoints(ear), triangles, minX, minY, invSize, 1);
      else if (pass === 1) earcutLinked(cureLocalIntersections(filterPoints(ear), triangles), triangles, minX, minY, invSize, 2);
      else if (pass === 2) splitEarcut(ear, triangles, minX, minY, invSize);
      break;
    }
  }
}
/* the triangle's bounds: x0, y0, x1, y1 */
const boundsOf = (a, b, c) => [
  a.x < b.x ? (a.x < c.x ? a.x : c.x) : b.x < c.x ? b.x : c.x, a.y < b.y ? (a.y < c.y ? a.y : c.y) : b.y < c.y ? b.y : c.y,
  a.x > b.x ? (a.x > c.x ? a.x : c.x) : b.x > c.x ? b.x : c.x, a.y > b.y ? (a.y > c.y ? a.y : c.y) : b.y > c.y ? b.y : c.y];
function isEar(ear) {
  const a = ear.prev, b = ear, c = ear.next;
  if (area(a, b, c) >= 0) return false;
  const [x0, y0, x1, y1] = boundsOf(a, b, c);
  for (let p = c.next; p !== a; p = p.next) if (p.x >= x0 && p.x <= x1 && p.y >= y0 && p.y <= y1 && pointInTriangle(a.x, a.y, b.x, b.y, c.x, c.y, p.x, p.y) && area(p.prev, p, p.next) >= 0) return false;
  return true;
}
function isEarHashed(ear, minX, minY, invSize) {
  const a = ear.prev, b = ear, c = ear.next;
  if (area(a, b, c) >= 0) return false;
  const [x0, y0, x1, y1] = boundsOf(a, b, c), minZ = zOrder(x0, y0, minX, minY, invSize), maxZ = zOrder(x1, y1, minX, minY, invSize);
  const inside = (p) => p.x >= x0 && p.x <= x1 && p.y >= y0 && p.y <= y1 && p !== a && p !== c && pointInTriangle(a.x, a.y, b.x, b.y, c.x, c.y, p.x, p.y) && area(p.prev, p, p.next) >= 0;
  let p = ear.prevZ, n = ear.nextZ;
  while (p && p.z >= minZ && n && n.z <= maxZ) { if (inside(p)) return false; p = p.prevZ; if (inside(n)) return false; n = n.nextZ; }
  while (p && p.z >= minZ) { if (inside(p)) return false; p = p.prevZ; }
  while (n && n.z <= maxZ) { if (inside(n)) return false; n = n.nextZ; }
  return true;
}
function cureLocalIntersections(start, triangles) {
  let p = start;
  do {
    const a = p.prev, b = p.next.next;
    if (!equals(a, b) && intersects(a, p, p.next, b) && locallyInside(a, b) && locallyInside(b, a)) {
      triangles.push((a.i / 2) | 0, (p.i / 2) | 0, (b.i / 2) | 0);
      removeNode(p); removeNode(p.next); p = start = b;
    }
    p = p.next;
  } while (p !== start);
  return filterPoints(p);
}
function splitEarcut(start, triangles, minX, minY, invSize) {
  let a = start;
  do {
    for (let b = a.next.next; b !== a.prev; b = b.next) {
      if (a.i !== b.i && isValidDiagonal(a, b)) {
        let c = splitPolygon(a, b);
        a = filterPoints(a, a.next); c = filterPoints(c, c.next);
        earcutLinked(a, triangles, minX, minY, invSize, 0); earcutLinked(c, triangles, minX, minY, invSize, 0);
        return;
      }
    }
    a = a.next;
  } while (a !== start);
}
function eliminateHoles(data, holeIndices, outer) {
  const queue = [];
  for (let i = 0; i < holeIndices.length; i++) {
    const start = holeIndices[i] * 2, end = i < holeIndices.length - 1 ? holeIndices[i + 1] * 2 : data.length, list = linkedList(data, start, end, false);
    if (list === list.next) list.steiner = true;
    queue.push(getLeftmost(list));
  }
  queue.sort((a, b) => a.x - b.x);
  for (const hole of queue) outer = eliminateHole(hole, outer);
  return outer;
}
function eliminateHole(hole, outer) {
  const bridge = findHoleBridge(hole, outer);
  if (!bridge) return outer;
  const reverse = splitPolygon(bridge, hole);
  filterPoints(reverse, reverse.next);
  return filterPoints(bridge, bridge.next);
}
function findHoleBridge(hole, outer) {
  let p = outer, qx = -Infinity, m;
  const hx = hole.x, hy = hole.y;
  do {
    if (hy <= p.y && hy >= p.next.y && p.next.y !== p.y) {
      const x = p.x + ((hy - p.y) * (p.next.x - p.x)) / (p.next.y - p.y);
      if (x <= hx && x > qx) { qx = x; m = p.x < p.next.x ? p : p.next; if (x === hx) return m; }
    }
    p = p.next;
  } while (p !== outer);
  if (!m) return null;
  const stop = m, mx = m.x, my = m.y; let tanMin = Infinity;
  p = m;
  do {
    if (hx >= p.x && p.x >= mx && hx !== p.x && pointInTriangle(hy < my ? hx : qx, hy, mx, my, hy < my ? qx : hx, hy, p.x, p.y)) {
      const tan = Math.abs(hy - p.y) / (hx - p.x);
      if (locallyInside(p, hole) && (tan < tanMin || (tan === tanMin && (p.x > m.x || (p.x === m.x && sectorContainsSector(m, p)))))) { m = p; tanMin = tan; }
    }
    p = p.next;
  } while (p !== stop);
  return m;
}
const sectorContainsSector = (m, p) => area(m.prev, m, p.prev) < 0 && area(p.next, m, m.next) < 0;
function indexCurve(start, minX, minY, invSize) {
  let p = start;
  do { if (p.z === 0) p.z = zOrder(p.x, p.y, minX, minY, invSize); p.prevZ = p.prev; p.nextZ = p.next; p = p.next; } while (p !== start);
  p.prevZ.nextZ = null; p.prevZ = null;
  sortLinked(p);
}
/* merge sort of the z-order chain (Simon Tatham's) */
function sortLinked(list) {
  let inSize = 1, numMerges;
  do {
    let p = list, tail = null; list = null; numMerges = 0;
    while (p) {
      numMerges++;
      let q = p, pSize = 0;
      for (let i = 0; i < inSize; i++) { pSize++; q = q.nextZ; if (!q) break; }
      let qSize = inSize;
      while (pSize > 0 || (qSize > 0 && q)) {
        let e;
        if (pSize !== 0 && (qSize === 0 || !q || p.z <= q.z)) { e = p; p = p.nextZ; pSize--; } else { e = q; q = q.nextZ; qSize--; }
        if (tail) tail.nextZ = e; else list = e;
        e.prevZ = tail; tail = e;
      }
      p = q;
    }
    tail.nextZ = null; inSize *= 2;
  } while (numMerges > 1);
  return list;
}
function zOrder(x, y, minX, minY, invSize) {
  x = ((x - minX) * invSize) | 0; y = ((y - minY) * invSize) | 0;
  x = (x | (x << 8)) & 0x00ff00ff; x = (x | (x << 4)) & 0x0f0f0f0f; x = (x | (x << 2)) & 0x33333333; x = (x | (x << 1)) & 0x55555555;
  y = (y | (y << 8)) & 0x00ff00ff; y = (y | (y << 4)) & 0x0f0f0f0f; y = (y | (y << 2)) & 0x33333333; y = (y | (y << 1)) & 0x55555555;
  return x | (y << 1);
}
function getLeftmost(start) { let p = start, left = start; do { if (p.x < left.x || (p.x === left.x && p.y < left.y)) left = p; p = p.next; } while (p !== start); return left; }
const pointInTriangle = (ax, ay, bx, by, cx, cy, px, py) =>
  (cx - px) * (ay - py) >= (ax - px) * (cy - py) && (ax - px) * (by - py) >= (bx - px) * (ay - py) && (bx - px) * (cy - py) >= (cx - px) * (by - py);
const isValidDiagonal = (a, b) =>
  (a.next.i !== b.i && a.prev.i !== b.i && !intersectsPolygon(a, b) && ((locallyInside(a, b) && locallyInside(b, a) && middleInside(a, b) && (area(a.prev, a, b.prev) || area(a, b.prev, b))) || (equals(a, b) && area(a.prev, a, a.next) > 0 && area(b.prev, b, b.next) > 0)));
const area = (p, q, r) => (q.y - p.y) * (r.x - q.x) - (q.x - p.x) * (r.y - q.y);
const equals = (p1, p2) => p1.x === p2.x && p1.y === p2.y;
const sign = (n) => (n > 0 ? 1 : n < 0 ? -1 : 0);
const onSegment = (p, q, r) => q.x <= Math.max(p.x, r.x) && q.x >= Math.min(p.x, r.x) && q.y <= Math.max(p.y, r.y) && q.y >= Math.min(p.y, r.y);
function intersects(p1, q1, p2, q2) {
  const o1 = sign(area(p1, q1, p2)), o2 = sign(area(p1, q1, q2)), o3 = sign(area(p2, q2, p1)), o4 = sign(area(p2, q2, q1));
  if (o1 !== o2 && o3 !== o4) return true;
  return (o1 === 0 && onSegment(p1, p2, q1)) || (o2 === 0 && onSegment(p1, q2, q1)) || (o3 === 0 && onSegment(p2, p1, q2)) || (o4 === 0 && onSegment(p2, q1, q2));
}
function intersectsPolygon(a, b) {
  let p = a;
  do { if (p.i !== a.i && p.next.i !== a.i && p.i !== b.i && p.next.i !== b.i && intersects(p, p.next, a, b)) return true; p = p.next; } while (p !== a);
  return false;
}
const locallyInside = (a, b) => (area(a.prev, a, a.next) < 0 ? area(a, b, a.next) >= 0 && area(a, a.prev, b) >= 0 : area(a, b, a.prev) < 0 || area(a, a.next, b) < 0);
function middleInside(a, b) {
  let p = a, inside = false; const px = (a.x + b.x) / 2, py = (a.y + b.y) / 2;
  do { if (p.y > py !== p.next.y > py && p.next.y !== p.y && px < ((p.next.x - p.x) * (py - p.y)) / (p.next.y - p.y) + p.x) inside = !inside; p = p.next; } while (p !== a);
  return inside;
}
/* joins a and b with a diagonal, splitting the ring in two; returns the new node beside b */
function splitPolygon(a, b) {
  const a2 = new EarNode(a.i, a.x, a.y), b2 = new EarNode(b.i, b.x, b.y), an = a.next, bp = b.prev;
  a.next = b; b.prev = a; a2.next = an; an.prev = a2; b2.next = a2; a2.prev = b2; bp.next = b2; b2.prev = bp;
  return b2;
}
function insertNode(i, x, y, last) {
  const p = new EarNode(i, x, y);
  if (!last) { p.prev = p; p.next = p; } else { p.next = last.next; p.prev = last; last.next.prev = p; last.next = p; }
  return p;
}
function removeNode(p) {
  p.next.prev = p.prev; p.prev.next = p.next;
  if (p.prevZ) p.prevZ.nextZ = p.nextZ;
  if (p.nextZ) p.nextZ.prevZ = p.prevZ;
}

/* ---------- the shapes ---------- */

/* a UV sphere: rows from the top pole down, optionally only part of it (phi round the y axis, theta from the top) */
export function SphereGeometry(radius = 1, widthSegments = 32, heightSegments = 16, phiStart = 0, phiLength = Math.PI * 2, thetaStart = 0, thetaLength = Math.PI) {
  widthSegments = Math.max(3, Math.floor(widthSegments)); heightSegments = Math.max(2, Math.floor(heightSegments));
  const thetaEnd = Math.min(thetaStart + thetaLength, Math.PI), grid = [], vertex = new Vector3(), normal = new Vector3(), indices = [], vertices = [], normals = [];
  let index = 0;
  for (let iy = 0; iy <= heightSegments; iy++) {
    const row = [], v = iy / heightSegments;
    for (let ix = 0; ix <= widthSegments; ix++) {
      const u = ix / widthSegments;
      vertex.x = -radius * Math.cos(phiStart + u * phiLength) * Math.sin(thetaStart + v * thetaLength);
      vertex.y = radius * Math.cos(thetaStart + v * thetaLength);
      vertex.z = radius * Math.sin(phiStart + u * phiLength) * Math.sin(thetaStart + v * thetaLength);
      vertices.push(vertex.x, vertex.y, vertex.z);
      normal.copy(vertex).normalize(); normals.push(normal.x, normal.y, normal.z);
      row.push(index++);
    }
    grid.push(row);
  }
  for (let iy = 0; iy < heightSegments; iy++) for (let ix = 0; ix < widthSegments; ix++) {
    const a = grid[iy][ix + 1], b = grid[iy][ix], c = grid[iy + 1][ix], d = grid[iy + 1][ix + 1];
    if (iy !== 0 || thetaStart > 0) indices.push(a, b, d);
    if (iy !== heightSegments - 1 || thetaEnd < Math.PI) indices.push(b, c, d);
  }
  return geometryOf(vertices, normals, indices);
}

/* a ring of radius round the z axis with a tube of radius tube, arc long */
export function TorusGeometry(radius = 1, tube = 0.4, radialSegments = 12, tubularSegments = 48, arc = Math.PI * 2) {
  radialSegments = Math.floor(radialSegments); tubularSegments = Math.floor(tubularSegments);
  const indices = [], vertices = [], normals = [], center = new Vector3(), vertex = new Vector3(), normal = new Vector3();
  for (let j = 0; j <= radialSegments; j++) for (let i = 0; i <= tubularSegments; i++) {
    const u = (i / tubularSegments) * arc, v = (j / radialSegments) * Math.PI * 2;
    vertex.x = (radius + tube * Math.cos(v)) * Math.cos(u); vertex.y = (radius + tube * Math.cos(v)) * Math.sin(u); vertex.z = tube * Math.sin(v);
    vertices.push(vertex.x, vertex.y, vertex.z);
    center.x = radius * Math.cos(u); center.y = radius * Math.sin(u);
    normal.subVectors(vertex, center).normalize(); normals.push(normal.x, normal.y, normal.z);
  }
  for (let j = 1; j <= radialSegments; j++) for (let i = 1; i <= tubularSegments; i++) {
    const a = (tubularSegments + 1) * j + i - 1, b = (tubularSegments + 1) * (j - 1) + i - 1, c = (tubularSegments + 1) * (j - 1) + i, d = (tubularSegments + 1) * j + i;
    indices.push(a, b, d, b, c, d);
  }
  return geometryOf(vertices, normals, indices);
}

/* a [radius, height] profile (Vector2 x, y) spun round the y axis */
export function LatheGeometry(points, segments = 12, phiStart = 0, phiLength = Math.PI * 2) {
  segments = Math.floor(segments); phiLength = clamp(phiLength, 0, Math.PI * 2);
  const indices = [], vertices = [], initNormals = [], normals = [], inverseSegments = 1.0 / segments, vertex = new Vector3(), normal = new Vector3(), curNormal = new Vector3(), prevNormal = new Vector3();
  const last = points.length - 1;
  /* a profile point's normal is the mean of its two segments' (the last keeps its segment's, unnormalized) */
  for (let j = 0; j <= last; j++) {
    if (j === last) { initNormals.push(prevNormal.x, prevNormal.y, prevNormal.z); continue; }
    const dx = points[j + 1].x - points[j].x, dy = points[j + 1].y - points[j].y;
    normal.x = dy * 1.0; normal.y = -dx; normal.z = dy * 0.0;
    if (j === 0) { prevNormal.copy(normal); normal.normalize(); }
    else { curNormal.copy(normal); normal.x += prevNormal.x; normal.y += prevNormal.y; normal.z += prevNormal.z; normal.normalize(); prevNormal.copy(curNormal); }
    initNormals.push(normal.x, normal.y, normal.z);
  }
  for (let i = 0; i <= segments; i++) {
    const phi = phiStart + i * inverseSegments * phiLength, sin = Math.sin(phi), cos = Math.cos(phi);
    for (let j = 0; j <= last; j++) {
      vertex.x = points[j].x * sin; vertex.y = points[j].y; vertex.z = points[j].x * cos;
      vertices.push(vertex.x, vertex.y, vertex.z);
      normals.push(initNormals[3 * j] * sin, initNormals[3 * j + 1], initNormals[3 * j] * cos);
    }
  }
  for (let i = 0; i < segments; i++) for (let j = 0; j < last; j++) {
    const base = j + i * points.length, a = base, b = base + points.length, c = base + points.length + 1, d = base + 1;
    indices.push(a, b, d, c, d, b);
  }
  return geometryOf(vertices, normals, indices);
}

/* a capsule standing on y: two half-spheres joined by a cylinder of length */
export function CapsuleGeometry(radius = 1, length = 1, capSegments = 4, radialSegments = 8) {
  const path = new Path();
  path.absarc(0, -length / 2, radius, Math.PI * 1.5, 0);
  path.absarc(0, length / 2, radius, 0, Math.PI * 0.5);
  return LatheGeometry(path.getPoints(capSegments), radialSegments);
}

/* a flat disc facing +z */
export function CircleGeometry(radius = 1, segments = 32, thetaStart = 0, thetaLength = Math.PI * 2) {
  segments = Math.max(3, segments);
  const indices = [], vertices = [0, 0, 0], normals = [0, 0, 1];
  for (let s = 0; s <= segments; s++) {
    const a = thetaStart + (s / segments) * thetaLength;
    vertices.push(radius * Math.cos(a), radius * Math.sin(a), 0); normals.push(0, 0, 1);
  }
  for (let i = 1; i <= segments; i++) indices.push(i, i + 1, 0);
  return geometryOf(vertices, normals, indices);
}

/* a cylinder along y, narrowing from radiusBottom to radiusTop, capped at both ends */
export function CylinderGeometry(radiusTop = 1, radiusBottom = 1, height = 1, radialSegments = 32, heightSegments = 1) {
  const thetaStart = 0, thetaLength = Math.PI * 2;
  radialSegments = Math.floor(radialSegments); heightSegments = Math.floor(heightSegments);
  const indices = [], vertices = [], normals = [], rows = [], halfHeight = height / 2, slope = (radiusBottom - radiusTop) / height, normal = new Vector3();
  let index = 0;
  for (let y = 0; y <= heightSegments; y++) {
    const row = [], v = y / heightSegments, radius = v * (radiusBottom - radiusTop) + radiusTop;
    for (let x = 0; x <= radialSegments; x++) {
      const theta = (x / radialSegments) * thetaLength + thetaStart, sin = Math.sin(theta), cos = Math.cos(theta);
      vertices.push(radius * sin, -v * height + halfHeight, radius * cos);
      normal.set(sin, slope, cos).normalize(); normals.push(normal.x, normal.y, normal.z);
      row.push(index++);
    }
    rows.push(row);
  }
  for (let x = 0; x < radialSegments; x++) for (let y = 0; y < heightSegments; y++) {
    const a = rows[y][x], b = rows[y + 1][x], c = rows[y + 1][x + 1], d = rows[y][x + 1];
    indices.push(a, b, d, b, c, d);
  }
  const cap = (top) => {
    const start = index, radius = top ? radiusTop : radiusBottom, sign = top ? 1 : -1;
    for (let x = 1; x <= radialSegments; x++) { vertices.push(0, halfHeight * sign, 0); normals.push(0, sign, 0); index++; }
    const end = index;
    for (let x = 0; x <= radialSegments; x++) {
      const theta = (x / radialSegments) * thetaLength + thetaStart, cos = Math.cos(theta), sin = Math.sin(theta);
      vertices.push(radius * sin, halfHeight * sign, radius * cos); normals.push(0, sign, 0); index++;
    }
    for (let x = 0; x < radialSegments; x++) { const c = start + x, i = end + x; if (top) indices.push(i, i + 1, c); else indices.push(i + 1, i, c); }
  };
  if (radiusTop > 0) cap(true);
  if (radiusBottom > 0) cap(false);
  return geometryOf(vertices, normals, indices);
}
export function ConeGeometry(radius = 1, height = 1, radialSegments = 32, heightSegments = 1) { return CylinderGeometry(0, radius, height, radialSegments, heightSegments); }

/* a box centered on the origin, one segment a side */
export function BoxGeometry(width = 1, height = 1, depth = 1) {
  const indices = [], vertices = [], normals = [];
  let count = 0;
  /* one face: u and v span it, w is the axis it faces along */
  const plane = (u, v, w, udir, vdir, width, height, depth) => {
    const vector = new Vector3();
    for (let iy = 0; iy < 2; iy++) {
      const y = iy * height - height / 2;
      for (let ix = 0; ix < 2; ix++) {
        const x = ix * width - width / 2;
        vector[u] = x * udir; vector[v] = y * vdir; vector[w] = depth / 2; vertices.push(vector.x, vector.y, vector.z);
        vector[u] = 0; vector[v] = 0; vector[w] = depth > 0 ? 1 : -1; normals.push(vector.x, vector.y, vector.z);
      }
    }
    const a = count, b = count + 2, c = count + 3, d = count + 1;
    indices.push(a, b, d, b, c, d);
    count += 4;
  };
  plane('z', 'y', 'x', -1, -1, depth, height, width);
  plane('z', 'y', 'x', 1, -1, depth, height, -width);
  plane('x', 'z', 'y', 1, 1, width, depth, height);
  plane('x', 'z', 'y', 1, -1, width, depth, -height);
  plane('x', 'y', 'z', 1, -1, width, height, depth);
  plane('x', 'y', 'z', -1, -1, width, height, -depth);
  return geometryOf(vertices, normals, indices);
}

/* an octahedron whose faces are each cut into (detail + 1)² triangles, pushed out onto the sphere */
export function OctahedronGeometry(radius = 1, detail = 0) {
  const corners = [1, 0, 0, -1, 0, 0, 0, 1, 0, 0, -1, 0, 0, 0, 1, 0, 0, -1], faces = [0, 2, 4, 0, 4, 3, 0, 3, 5, 0, 5, 2, 1, 2, 5, 1, 5, 3, 1, 3, 4, 1, 4, 2];
  const buffer = [], push = (p) => buffer.push(p.x, p.y, p.z), corner = (i) => new Vector3(corners[i * 3], corners[i * 3 + 1], corners[i * 3 + 2]);
  const cols = detail + 1;
  for (let f = 0; f < faces.length; f += 3) {
    const a = corner(faces[f]), b = corner(faces[f + 1]), c = corner(faces[f + 2]), v = [];
    for (let i = 0; i <= cols; i++) {
      v[i] = [];
      const aj = a.clone().lerp(c, i / cols), bj = b.clone().lerp(c, i / cols), rows = cols - i;
      for (let j = 0; j <= rows; j++) v[i][j] = j === 0 && i === cols ? aj : aj.clone().lerp(bj, j / rows);
    }
    for (let i = 0; i < cols; i++) for (let j = 0; j < 2 * (cols - i) - 1; j++) {
      const k = Math.floor(j / 2);
      if (j % 2 === 0) { push(v[i][k + 1]); push(v[i + 1][k]); push(v[i][k]); }
      else { push(v[i][k + 1]); push(v[i + 1][k + 1]); push(v[i + 1][k]); }
    }
  }
  const p = new Vector3();
  for (let i = 0; i < buffer.length; i += 3) { p.set(buffer[i], buffer[i + 1], buffer[i + 2]).normalize().multiplyScalar(radius); buffer[i] = p.x; buffer[i + 1] = p.y; buffer[i + 2] = p.z; }
  const g = geometryOf(buffer, buffer.slice());
  if (detail === 0) g.computeVertexNormals(); else g.normalizeNormals();
  return g;
}

/* a tube of radius round a curve, using its parallel-transport frames */
export function TubeGeometry(path, tubularSegments = 64, radius = 1, radialSegments = 8) {
  const frames = path.computeFrenetFrames(tubularSegments), vertices = [], normals = [], indices = [], normal = new Vector3();
  let P = new Vector3();
  for (let i = 0; i <= tubularSegments; i++) {
    P = path.getPointAt(i / tubularSegments, P);
    const N = frames.normals[i], B = frames.binormals[i];
    for (let j = 0; j <= radialSegments; j++) {
      const v = (j / radialSegments) * Math.PI * 2, sin = Math.sin(v), cos = -Math.cos(v);
      normal.x = cos * N.x + sin * B.x; normal.y = cos * N.y + sin * B.y; normal.z = cos * N.z + sin * B.z; normal.normalize();
      normals.push(normal.x, normal.y, normal.z);
      vertices.push(P.x + radius * normal.x, P.y + radius * normal.y, P.z + radius * normal.z);
    }
  }
  for (let j = 1; j <= tubularSegments; j++) for (let i = 1; i <= radialSegments; i++) {
    const a = (radialSegments + 1) * (j - 1) + (i - 1), b = (radialSegments + 1) * j + (i - 1), c = (radialSegments + 1) * j + i, d = (radialSegments + 1) * (j - 1) + i;
    indices.push(a, b, d, b, c, d);
  }
  return geometryOf(vertices, normals, indices);
}

/* a flat outline facing +z, cut into triangles */
export function ShapeGeometry(shape, curveSegments = 12) {
  const points = shape.extractPoints(curveSegments), holes = points.holes;
  let outline = points.shape;
  if (!isClockWise(outline)) outline = outline.reverse();
  holes.forEach((h, i) => { if (isClockWise(h)) holes[i] = h.reverse(); });
  const faces = triangulateShape(outline, holes);
  for (const h of holes) outline = outline.concat(h);
  const vertices = [], normals = [];
  for (const p of outline) { vertices.push(p.x, p.y, 0); normals.push(0, 0, 1); }
  return geometryOf(vertices, normals, faces.flat());
}

/* An outline pushed depth along +z, with rounded edges: bevelSegments rings grow the outline by
   bevelSize as they rise bevelThickness off each face. Unshared corners, normals per face. */
export function ExtrudeGeometry(shape, options = {}) {
  const curveSegments = options.curveSegments ?? 12, depth = options.depth ?? 1, bevelEnabled = options.bevelEnabled ?? true;
  const bevelThickness = bevelEnabled ? options.bevelThickness ?? 0.2 : 0, bevelSize = bevelEnabled ? options.bevelSize ?? bevelThickness - 0.1 : 0;
  const bevelSegments = bevelEnabled ? options.bevelSegments ?? 3 : 0, steps = 1, bevelOffset = 0;
  const shapePoints = shape.extractPoints(curveSegments), holes = shapePoints.holes;
  let vertices = shapePoints.shape;
  if (!isClockWise(vertices)) { vertices = vertices.reverse(); holes.forEach((h, i) => { if (isClockWise(h)) holes[i] = h.reverse(); }); }
  const faces = triangulateShape(vertices, holes), contour = vertices;
  for (const h of holes) vertices = vertices.concat(h);
  const scalePt2 = (pt, vec, size) => vec.clone().multiplyScalar(size).add(pt);
  const vlen = vertices.length, placeholder = [], v = (x, y, z) => placeholder.push(x, y, z);
  /* how a point moves as the outline grows by one unit: along the bisector of its two edges */
  const bevelVec = (inPt, inPrev, inNext) => {
    let tx, ty, shrink;
    const px = inPt.x - inPrev.x, py = inPt.y - inPrev.y, nx = inNext.x - inPt.x, ny = inNext.y - inPt.y, prevLenSq = px * px + py * py;
    if (Math.abs(px * ny - py * nx) > Number.EPSILON) {
      const prevLen = Math.sqrt(prevLenSq), nextLen = Math.sqrt(nx * nx + ny * ny);
      const psx = inPrev.x - py / prevLen, psy = inPrev.y + px / prevLen, nsx = inNext.x - ny / nextLen, nsy = inNext.y + nx / nextLen;
      const sf = ((nsx - psx) * ny - (nsy - psy) * nx) / (px * ny - py * nx);
      tx = psx + px * sf - inPt.x; ty = psy + py * sf - inPt.y;
      const lenSq = tx * tx + ty * ty;
      if (lenSq <= 2) return new Vector2(tx, ty);
      shrink = Math.sqrt(lenSq / 2);
    } else {
      let same = false;
      if (px > Number.EPSILON) { if (nx > Number.EPSILON) same = true; }
      else if (px < -Number.EPSILON) { if (nx < -Number.EPSILON) same = true; }
      else if (Math.sign(py) === Math.sign(ny)) same = true;
      if (same) { tx = -py; ty = px; shrink = Math.sqrt(prevLenSq); } else { tx = px; ty = py; shrink = Math.sqrt(prevLenSq / 2); }
    }
    return new Vector2(tx / shrink, ty / shrink);
  };
  const movesOf = (ring) => ring.map((p, i) => bevelVec(p, ring[i === 0 ? ring.length - 1 : i - 1], ring[i === ring.length - 1 ? 0 : i + 1]));
  const contourMoves = movesOf(contour), holeMoves = holes.map(movesOf), vertexMoves = contourMoves.concat(...holeMoves);
  const ring = (b, z) => {
    const t = b / bevelSegments, bs = bevelSize * Math.sin((t * Math.PI) / 2) + bevelOffset, zz = bevelThickness * Math.cos((t * Math.PI) / 2);
    contour.forEach((p, i) => { const q = scalePt2(p, contourMoves[i], bs); v(q.x, q.y, z(zz)); });
    holes.forEach((h, k) => h.forEach((p, i) => { const q = scalePt2(p, holeMoves[k][i], bs); v(q.x, q.y, z(zz)); }));
  };
  for (let b = 0; b < bevelSegments; b++) ring(b, (z) => -z);
  const bs = bevelSize + bevelOffset;
  for (let s = 0; s <= steps; s++) for (let i = 0; i < vlen; i++) {
    const q = bevelEnabled ? scalePt2(vertices[i], vertexMoves[i], bs) : vertices[i];
    v(q.x, q.y, s === 0 ? 0 : (depth / steps) * s);
  }
  for (let b = bevelSegments - 1; b >= 0; b--) ring(b, (z) => depth + z);
  const out = [], put = (i) => out.push(placeholder[i * 3], placeholder[i * 3 + 1], placeholder[i * 3 + 2]);
  const top = vlen * (steps + bevelSegments * 2);
  for (const f of faces) { put(f[2]); put(f[1]); put(f[0]); }
  for (const f of faces) { put(f[0] + top); put(f[1] + top); put(f[2] + top); }
  const walls = (ring, offset) => {
    for (let i = ring.length - 1; i >= 0; i--) {
      const j = i, k = i === 0 ? ring.length - 1 : i - 1;
      for (let s = 0; s < steps + bevelSegments * 2; s++) {
        const a = offset + j + vlen * s, b = offset + k + vlen * s, c = offset + k + vlen * (s + 1), d = offset + j + vlen * (s + 1);
        put(a); put(b); put(d); put(b); put(c); put(d);
      }
    }
  };
  walls(contour, 0);
  let offset = contour.length;
  for (const h of holes) { walls(h, offset); offset += h.length; }
  const g = geometryOf(out);
  g.computeVertexNormals();
  return g;
}
