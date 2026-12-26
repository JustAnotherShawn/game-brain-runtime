// The algorithm and its constants come from fdlibm's e_exp.c, which carries this notice:
//
//   ====================================================
//   Copyright (C) 2004 by Sun Microsystems, Inc. All rights reserved.
//
//   Permission to use, copy, modify, and distribute this
//   software is freely granted, provided that this notice
//   is preserved.
//   ====================================================
//
// Portable exp: the fdlibm algorithm (e_exp.c) in plain double arithmetic. JavaScript engines do not agree on
// Math.exp (Node 26 is within 1 ulp, Chrome 159 rounds correctly), so a choice near a threshold could differ between
// a browser and Node. Every engine computes this function bit for bit the same.
const f = new Float64Array(1), u = new Uint32Array(f.buffer);
const LE = new Uint8Array(new Uint16Array([1]).buffer)[0] === 1;
const HI = LE ? 1 : 0, LO = LE ? 0 : 1;
const ln2HI = [6.93147180369123816490e-01, -6.93147180369123816490e-01];
const ln2LO = [1.90821492927058770002e-10, -1.90821492927058770002e-10];
const halF = [0.5, -0.5];
const P1 = 1.66666666666666019037e-01, P2 = -2.77777777770155933842e-03, P3 = 6.61375632143793436117e-05,
  P4 = -1.65339022054652515390e-06, P5 = 4.13813679705723846039e-08;
const invln2 = 1.44269504088896338700e+00, two1023 = 8.988465674311579539e307, twom1000 = 9.33263618503218878990e-302;
function pow2(hi) { u[HI] = hi >>> 0; u[LO] = 0; return f[0]; }
export function exp(x) {
  f[0] = x;
  let hx = u[HI];
  const xsb = hx >>> 31;
  hx &= 0x7fffffff;
  let k = 0, hi = 0, lo = 0;
  if (hx >= 0x40862E42) {
    if (hx >= 0x7ff00000) {
      if (((hx & 0xfffff) | u[LO]) !== 0) return x + x;
      return xsb === 0 ? x : 0;
    }
    if (x > 7.09782712893383973096e+02) return Infinity;
    if (x < -7.45133219101941108420e+02) return 0;
  }
  if (hx > 0x3fd62e42) {
    if (hx < 0x3FF0A2B2) {
      if (x === 1) return Math.E;
      hi = x - ln2HI[xsb]; lo = ln2LO[xsb]; k = 1 - xsb - xsb;
    } else {
      k = Math.trunc(invln2 * x + halF[xsb]);
      hi = x - k * ln2HI[0];
      lo = k * ln2LO[0];
    }
    x = hi - lo;
  } else if (hx < 0x3e300000) {
    if (1.0e300 + x > 1) return 1 + x;
  }
  const t = x * x;
  const twopk = k >= -1021 ? pow2(0x3ff00000 + (k << 20)) : pow2(0x3ff00000 + ((k + 1000) << 20));
  const c = x - t * (P1 + t * (P2 + t * (P3 + t * (P4 + t * P5))));
  if (k === 0) return 1 - ((x * c) / (c - 2) - x);
  const y = 1 - ((lo - (x * c) / (2 - c)) - hi);
  if (k === 1024) return y * 2 * two1023;
  return k >= -1021 ? y * twopk : y * twopk * twom1000;
}
