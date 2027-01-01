// Inside the Tachie model component. Coordinates refer to the two padded PNGs.
function createPalco(model) {
  const { width, height } = model.assets
  if (width !== 1420 || height !== 1424) return
  const filter = new PalcoFilter(undefined, `
    precision highp float;
    varying vec2 vTextureCoord;
    uniform sampler2D uSampler;
    uniform vec4 inputSize, outputFrame, inputClamp;
    uniform vec4 frame, eyes, mouth, motion, gaze;
    float zone(vec2 p, vec2 size) {
      return 1.0-smoothstep(.64,1.0,length(p/size));
    }
    void main() {
      vec2 q = (vTextureCoord*inputSize.xy+outputFrame.xy-frame.xy)/frame.z;
      vec2 p = q;
      float t=motion.x, song=motion.w;
      vec2 center=(eyes.xy+eyes.zw)*.5;
      vec2 d=p-center;
      float upper=1.0-smoothstep(180.,950.,d.y);
      float swing=sin(t*3.4)*song;
      p.x+=upper*(5.*sin(t*1.2)+swing*23.+gaze.x*6.);
      p.y+=upper*(4.*sin(t*1.85)+motion.y*song*14.);
      p-=vec2(-d.y,d.x)*upper*(.012*sin(t*1.4)+.035*swing+.02*gaze.x);
      // The curls, sleeves and loose ends lag behind the torso.
      float loose=smoothstep(120.,300.,abs(d.x))*(1.-smoothstep(540.,860.,d.y));
      p.x+=loose*(9.+song*12.)*sin(t*2.4-d.y*.009);
      p.y+=loose*6.*sin(t*2.9+d.x*.009);
      p.x-=d.x*.012*sin(t*1.85)*zone(d-vec2(0.,245.),vec2(230.,255.));
      p.x+=sin(t*2.2-d.y*.01)*(4.+song*6.)*zone(d-vec2(0.,520.),vec2(400.,210.));
      vec2 eye=p.x<center.x?eyes.xy:eyes.zw;
      vec2 e=p-eye;
      float size=1.25;
      float blink=motion.z;
      float eyeMask=zone(e,vec2(23.,21.)*size);
      p-=gaze.xy*eyeMask*3.;
      p.y+=eyeMask*(e.y+.29*e.x)*blink*.35;
      vec2 f=p-mouth.xy;
      float h=f.y+.415*f.x;
      float lip=1.-smoothstep(.87,1.,length(vec2(f.x-1.,h-8.)/mouth.zw));
      float open=clamp(.035+motion.y*.98+gaze.z,.035,1.);
      vec2 uv=vTextureCoord+(p-q)*frame.z*inputSize.zw;
      vec4 color=texture2D(uSampler,clamp(uv,inputClamp.xy,inputClamp.zw));
      // Composite a single compressed copy of the open mouth over a clean patch.
      // Sampling past the lips would pull the chin or the collar into the face.
      if(lip>0.){
        float sourceY=h/open;
        vec2 sampleUV=uv+vec2(0.,clamp(sourceY,-6.,26.)-h)*frame.z*inputSize.zw;
        vec4 skin=vec4(1.,.919,.872,1.);
        float line=(1.-smoothstep(.32,1.35,abs(h-2.+.009*f.x*f.x)))*(1.-smoothstep(16.,21.,abs(f.x)));
        vec4 smile=mix(skin,vec4(.36,.13,.16,1.),line);
        vec4 singing=mix(skin,texture2D(uSampler,clamp(sampleUV,inputClamp.xy,inputClamp.zw)),
          smoothstep(-6.,-3.,sourceY)*(1.-smoothstep(23.,26.,sourceY)));
        color=mix(color,mix(smile,singing,smoothstep(.085,.27,open)),lip*(1.-gaze.w));
      }
      float lid=1.-smoothstep(.9,2.8,abs(e.y+.30*e.x+4.-.012*e.x*e.x));
      color.rgb=mix(color.rgb,mix(vec3(1.,.855,.80),vec3(.19,.09,.15),lid),
                    smoothstep(.32,.93,blink)*zone(e,vec2(26.,22.)*size)*color.a);
      gl_FragColor=color;
    }`, {
    frame:new Float32Array(4), motion:new Float32Array(4),
    gaze:new Float32Array(4),
    eyes:new Float32Array([641,311,735,278]),
    mouth:new Float32Array([701,344,31,22])
  })
  filter.padding=48
  const channel=new BroadcastChannel('wildos-palco-v1')
  let level=0, kick=0, beat=0, lastAudio=0, feeling=0, until=0, full=false
  let x=0,y=0,raf,last=0,nextBlink=performance.now()+1800
  let lastVoice=-Infinity
  filter.uniforms.gaze[3]=1
  const samples=new Float32Array(1024)
  channel.onmessage=({data})=>{
    if(typeof data.full==='boolean')full=data.full
    if(Number.isFinite(data.level)){
      level=data.level
      kick=data.kick
      lastAudio=performance.now()
    }
  }
  const pointer=e=>{
    x=Math.max(-1,Math.min(1,e.clientX/innerWidth*2-1))
    y=Math.max(-1,Math.min(1,e.clientY/innerHeight*2-1))
  }
  window.addEventListener('pointermove',pointer)
  function tick(now){
    raf=requestAnimationFrame(tick)
    if(props.paused || document.hidden || now-last<32)return
    last=now
    const {sprite}=model
    const ratio=props.app.stage.scale.x
    const zoom=full?1:1.97
    const k=Math.min(props.width/width,props.height/height)*scale.value*zoom
    sprite.scale.set(k)
    sprite.position.set(props.width/2+position.value.x,
      (full?props.height/2:52+height*k/2)+position.value.y)
    const u=filter.uniforms
    u.frame.set([(sprite.x-width*k/2)*ratio,(sprite.y-height*k/2)*ratio,k*ratio,0])
    let rms=0
    if(window.wildosSpeechMeter){
      window.wildosSpeechMeter.getFloatTimeDomainData(samples)
      for(const v of samples)rms+=v*v
    }
    if(now-lastAudio>220)level=kick=0
    beat+=(kick-beat)*.27
    if(now>nextBlink+180)nextBlink=now+2300+Math.random()*3500
    const blink=Math.max(0,1-Math.abs(now-nextBlink-90)/90)
    const target=Math.min(1,Math.max(level,Math.sqrt(rms/samples.length)*9))
    if(target>.04 || kick>.08)lastVoice=now
    // Restore the original open smile after pauses, not between syllables.
    const resting=now<until && feeling<0 ? 0 : Math.min(1,Math.max(0,(now-lastVoice-380)/240))
    u.motion.set([now/1000,u.motion[1]*.38+target*.62,blink,beat])
    u.gaze.set([u.gaze[0]*.86+x*.14,u.gaze[1]*.86+y*.14,now<until?feeling:0,resting])
    render()
  }
  raf=requestAnimationFrame(tick)
  return {filter,emotion(name){
    feeling=({happy:.33,surprised:.6,curious:.16,angry:-.04,sad:-.055})[name]??0
    until=performance.now()+2200
    if(name==='happy')nextBlink=performance.now()
  },dispose(){
    cancelAnimationFrame(raf)
    window.removeEventListener('pointermove',pointer)
    channel.close()
    filter.destroy()
  }}
}
