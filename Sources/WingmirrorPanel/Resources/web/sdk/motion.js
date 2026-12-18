// WebGL 2 scenes for the shared backdrop. TWGL handles compilation and uniform
// bindings. All geometry is generated from vertex IDs, time and the current field.
// No sprites, textures, frame history or per-particle uploads.
window.wmMotion = (() => {
  "use strict";
  const header = `#version 300 es
    precision highp float;
    uniform float time, strength, pixelScale;
    uniform vec2 size;
    uniform vec4 crop;
    uniform vec3 a, b, c;
    vec4 project(vec2 xy) {
      vec2 p = (xy * size - crop.xy) / crop.zw;
      return vec4(p.x * 2. - 1., 1. - p.y * 2., 0., 1.);
    }
    vec3 ink(float x) {
      return mix(mix(a, b, smoothstep(0., .5, x)), c, smoothstep(.5, 1., x));
    }
    float hash(float x) {
      x = fract(x * .1031);
      x *= x + 33.33;
      return fract(x * (x + x));
    }
  `;
  const output = `
    out vec4 pixel;
    void light(vec3 rgb) {
      vec3 colour = clamp(rgb * strength, 0., 1.);
      pixel = vec4(colour, max(max(colour.r, colour.g), colour.b));
    }
  `;

  // Sample the folds at the vertices of narrow vertical strips. The two edges
  // travel at different speeds. Where they cross, the fabric turns inside out.
  const silkVertex = `
    out vec2 uv;
    out vec3 ridge, span, gleam, tint;
    uniform float slices;
    void main() {
      float x = float(gl_VertexID / 2) / slices;
      uv = vec2(x, float(gl_VertexID % 2));
      for (int j = 0; j < 3; ++j) {
        float k = float(j);
        float u = x * (5.4 + .59*k) - 1.7*k;
        float ph = u - (.29 + .033*k)*time + .54*sin(u*1.6 + .20*time + 2.1*k);
        float turn = u*1.45 + .23*time + k*3.4;
        ridge[j] = .41 + .095*k + .21*sin(ph) + .072*cos(turn);
        span[j] = .28*cos(turn*.72 + .67*sin(ph)) + .07*sin(2.*ph - .12*time);
        gleam[j] = .5 + .5*cos(u*1.24 - .53*time + k);
        tint[j] = .5 + .48*sin(u*.96 - .18*time + 1.89*k);
      }
      gl_Position = project(uv);
    }`;
  const silkFragment = `
    in vec2 uv;
    in vec3 ridge, span, gleam, tint;
    void main() {
      vec3 colour = .018 * a;
      for (int j = 0; j < 3; ++j) {
        float dy = uv.y - ridge[j];
        float d = abs(dy);
        float wide = max(.008, abs(span[j]));
        float z = dy * sign(span[j]) / wide;
        float inside = smoothstep(-.015, .015, z) * (1.-smoothstep(.08, 1., z));
        float phase = 6.283185 * 21. * z;
        // Dissolve individual threads as their separation falls below a pixel.
        float threads = (1. - smoothstep(1., 4., fwidth(phase))) * cos(phase);
        float rim = 1.-smoothstep(.0, max(.0028, 1.55*fwidth(dy)), d);
        float glow = .34/(1.+d*d*820.) + .105/(1.+d*d*23.);
        float fibre = inside*(.32 + .18*threads)/(1.+3.*abs(z));
        vec3 dye = ink(tint[j]);
        colour += (.55 + .45*gleam[j]) * (dye*(glow + fibre) +
          mix(dye, vec3(1.), .32) * (.48*rim + .28/(1.+d*d*32000.)));
      }
      light(colour / (1. + .36*colour));
    }`;

  // Each particle samples a short section of a time-varying current. Samples
  // behind the leading tip use earlier times so the tail follows its path.
  const flowVertex = `
    uniform float steps;
    out vec2 trail;
    out vec3 dye;
    void main() {
      float i = float(gl_InstanceID) + 1.;
      float along = float(gl_VertexID/2) / steps;
      float side = float(gl_VertexID%2)*2.-1.;
      float depth = hash(i*3.1);
      float speed = .018 + .038*depth;
      float band = hash(i*1.73)*1.58 - .29;
      float lag = (1.-along)*(.58 + 1.9*hash(i*6.4));
      float t = time - lag;
      float x = 1.30*fract(hash(i) + speed*time) - .05 - speed*lag;
      float bend = 7.8*x + 3.5*band - .26*t + .18*hash(i*2.3);
      float y = band + .22*sin(bend) + .082*cos(13.*x - .9*band + .19*t)
                    + .045*sin(bend*1.5 + .36*t);
      float width = (1.7 + 2.7*depth) * (.48+.52*along);
      gl_Position = project(vec2(x,y+side*width/size.y));
      trail = vec2(along,side);
      dye = ink(hash(i*9.3)) * (.33 + .65*depth);
    }`;
  const flowFragment = `
    in vec2 trail;
    in vec3 dye;
    void main() {
      float along = trail.x, r = abs(trail.y);
      float core = 1.-smoothstep(.04, max(.3,fwidth(trail.y)), r);
      float glow = .18*(1.-r)*(1.-r);
      float tip = smoothstep(.92,1.,along);
      light((dye + vec3(.44)*tip) * (core+glow) * along*along);
    }`;

  const pointVertex = `
    out vec3 dye;
    void main() {
      float i = float(gl_VertexID) + 1.;
      float depth = hash(5.91*i);
      float speed = .24 + .76*depth;
      float phase = 6.283185*hash(2.52*i);
      float pulse = .5 + .5*sin(phase + time*(.44+depth));
      float x = hash(i);
      float y = hash(i*3.21);
      #ifdef EMBERS
        float age = fract(y + time*speed*.096);
        y = 1.04-1.1*age;
        x += .019*sin(phase + 9.*age) + .026*sin(5.*age + .52*time);
        dye = ink(.15+.8*depth) * (1.-smoothstep(.15,1.,age)) * (.6+.4*pulse);
      #else
        x = fract(x + .006*speed*time);
        y += .021*sin(phase + .21*time);
        dye = mix(ink(hash(i*7.14)),vec3(1.),.12+.8*hash(i*4.4))
                * (.38+.62*pulse)*(.4+.6*depth);
      #endif
      gl_PointSize = max(3., (5. + 14.*depth*depth)*pixelScale);
      gl_Position = project(vec2(x,y));
    }`;
  const pointFragment = `
    in vec3 dye;
    void main() {
      vec2 p = gl_PointCoord*2.-1.;
      #ifdef EMBERS
        p.x *= 1.5;
      #endif
      float r = dot(p,p);
      light(dye * (1. - smoothstep(.001,.061,r) + .36/(1.+r*11.)) * (1.-smoothstep(.45,1.,r)));
    }`;

  const fieldVertex = `
    out vec2 uv;
    void main() {
      uv = vec2(gl_VertexID == 1 ? 2. : 0., gl_VertexID == 2 ? 2. : 0.);
      gl_Position = project(uv);
    }`;
  const fieldFragment = `
    in vec2 uv;
    #ifdef DRIFT
      uniform vec4 lobes[12];
      uniform int count;
    #endif
    void main() {
      #ifdef DRIFT
        vec3 rgb = .012*a;
        vec2 q = uv + .054*sin(uv.yx*6. + vec2(.23,-.2)*time);
        for (int j=0; j<12; ++j) {
          if (j>=count) break;
          vec4 l = lobes[j];
          vec2 p = (q-l.xy)*vec2(1.65,.95);
          float r = dot(p,p)*l.z;
          rgb += ink(l.w)*(.56/(1.+r*r));
        }
        light(rgb*inversesqrt(float(count)*.52+.5));
      #elif defined(EMBERS)
        float g = uv.y*uv.y;
        light(mix(a,b,uv.x) * (.38 + .04*sin(.7*time + 11.*uv.x))*g*g*g);
      #else
        vec2 p = uv - vec2(.54 + .23*sin(.10*time),.44);
        light(ink(uv.x)*(.018+.106/(1.+dot(p,p)*9.)));
      #endif
    }`;

  function create(gl, kind) {
    const lib = window.wmTWGL;
    const programs = [];
    const define = "#define " + kind.toUpperCase() + "\n";
    function program(vertex, fragment) {
      const info = lib.createProgramInfo(gl, [header+define+vertex, header+define+output+fragment]);
      if (!info) throw Error("Could not compile " + kind);
      programs.push(info);
      return info;
    }
    let field, particles;
    try {
      field = kind === "silk" ? program(silkVertex, silkFragment) : program(fieldVertex, fieldFragment);
      if (kind === "flow") particles = program(flowVertex, flowFragment);
      if (kind === "stars" || kind === "embers") particles = program(pointVertex, pointFragment);
    } catch (error) {
      for (const p of programs) gl.deleteProgram(p.program);
      throw error;
    }
    gl.blendFunc(gl.ONE, gl.ONE);
    function use(info, uniforms) {
      gl.useProgram(info.program);
      lib.setUniforms(info, uniforms);
    }
    return {
      draw(u, count) {
        gl.viewport(0, 0, gl.drawingBufferWidth, gl.drawingBufferHeight);
        gl.disable(gl.BLEND);
        use(field, u);
        if (kind === "silk") gl.drawArrays(gl.TRIANGLE_STRIP, 0, (u.slices+1)*2);
        else gl.drawArrays(gl.TRIANGLES, 0, 3);
        if (particles) {
          gl.enable(gl.BLEND);
          use(particles, u);
          if (kind === "flow") gl.drawArraysInstanced(gl.TRIANGLE_STRIP, 0, (u.steps+1)*2, count);
          else gl.drawArrays(gl.POINTS, 0, count);
        }
      },
      destroy() {
        gl.useProgram(null);
        for (const p of programs) gl.deleteProgram(p.program);
        gl.getExtension("WEBGL_lose_context")?.loseContext();
      },
    };
  }
  return create;
})();
