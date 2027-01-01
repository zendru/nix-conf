// Floating chat owns playback; only levels and viewport preferences cross windows.
let releaseKaraoke
onMounted(() => {
  const host = document.createElement('div')
  host.id = 'wildos-karaoke'
  host.style.cssText = 'position:fixed;z-index:9999;right:14px;top:62px;pointer-events:auto;-webkit-app-region:no-drag'
  const root = host.attachShadow({mode:'open'})
  root.innerHTML = `
    <style>
      :host{font:14px system-ui;color:#fff}
      button,label{cursor:pointer;background:#38334b;color:inherit;border:none;border-radius:10px;padding:8px 12px;font:inherit}
      button:hover,label:hover{background:#64496a}
      #toggle{display:block;margin-left:auto;font-size:19px;line-height:20px;border-radius:50%;background:#ae3459;box-shadow:0 2px 8px #251a3333}
      section{width:min(315px,80vw);margin-top:6px;padding:16px;background:#211e30f7;border-radius:18px;box-shadow:0 5px 22px #15122444}
      header,footer{display:flex;align-items:center;justify-content:space-between;gap:6px}
      strong{font-size:17px} #name{overflow-wrap:anywhere;color:#ffd3df;margin:12px 0}
      audio{width:100%;height:38px} footer{margin-top:12px;font-size:12px}
      #lyrics{text-align:center;white-space:pre-wrap;max-height:130px;overflow:auto;font-size:16px;padding-top:8px}
      input:focus-visible+label{outline:2px solid white}
    </style>
    <button id="toggle" title="Karaokê · Alt+K" aria-label="Karaokê" aria-expanded="false">♫</button>
    <section hidden>
      <header><strong>Karaokê</strong><button id="view">Corpo inteiro</button></header>
      <div id="name">Teto · áudio do vídeo</div>
      <audio controls preload="metadata"></audio>
      <div id="lyrics"></div>
      <footer>
        <input type="file" accept="audio/*,video/webm,video/mp4" id="track" hidden><label for="track">Abrir áudio</label>
        <input type="file" accept=".lrc" id="lrc" hidden><label for="lrc">Letra LRC</label>
        <button id="stop">Parar</button>
      </footer>
    </section>`
  document.body.append(host)
  const el = s=>root.querySelector(s)
  const audio=el('audio'), channel=new BroadcastChannel('wildos-palco-v1')
  let ctx, meter, timer, url, full=false, lines=[]
  const samples=new Uint8Array(512)
  const reset=()=>{
    clearInterval(timer)
    channel.postMessage({level:0,kick:0,full})
  }
  function update(){
    meter.getByteFrequencyData(samples)
    const energy=(a,b)=>{
      const start=Math.floor(a*meter.fftSize/ctx.sampleRate)
      const end=Math.ceil(b*meter.fftSize/ctx.sampleRate)
      let total=0
      for(let i=start;i<end;i++)total+=samples[i]
      return total/(end-start)
    }
    const clamp=v=>Math.max(0,Math.min(1,v))
    channel.postMessage({level:clamp((energy(350,3600)-51)/106),kick:clamp((energy(45,175)-72)/150),full})
    const text=lines.findLast(([t])=>t<=audio.currentTime)?.[1]??''
    if(el('#lyrics').textContent!==text)el('#lyrics').textContent=text
  }
  audio.onplay=async()=>{
    if(!ctx){
      ctx=new AudioContext()
      meter=ctx.createAnalyser()
      meter.fftSize=1024
      meter.smoothingTimeConstant=.32
      ctx.createMediaElementSource(audio).connect(meter).connect(ctx.destination)
    }
    await ctx.resume()
    clearInterval(timer)
    if(!audio.paused)timer=setInterval(update,33)
  }
  audio.onpause=audio.onended=reset
  audio.onerror=()=>{el('#name').textContent='Selecione um arquivo em Abrir áudio.';reset()}
  audio.volume=.45
  audio.src=new URL('file:///home/Yuhw/Downloads/AIRI-Karaoke/Teto.ogg').href
  el('#track').onchange=e=>{
    const file=e.target.files[0]
    if(!file)return
    audio.pause()
    if(url)URL.revokeObjectURL(url)
    url=URL.createObjectURL(file)
    audio.src=url
    el('#name').textContent=file.name
    lines=[]
    el('#lyrics').textContent=''
    e.target.value=''
  }
  el('#lrc').onchange=async e=>{
    const file=e.target.files[0]
    if(!file)return
    if(file.size>1024*1024){el('#lyrics').textContent='Letra acima de 1 MB';return}
    lines=(await file.text()).split(/\r?\n/).flatMap(row=>
      [...row.matchAll(/\[(\d+):(\d+(?:\.\d+)?)\]/g)].map(m=>
        [Number(m[1])*60+Number(m[2]),row.replace(/\[.*?\]/g,'').trim()])
    ).sort((a,b)=>a[0]-b[0])
    el('#lyrics').textContent=lines.length?'Letra carregada':'Sem linhas sincronizadas'
    e.target.value=''
  }
  el('#stop').onclick=()=>{audio.pause();audio.currentTime=0;el('#lyrics').textContent='';reset()}
  el('#view').onclick=()=>{
    full=!full
    el('#view').textContent=full?'Retrato':'Corpo inteiro'
    channel.postMessage({full})
  }
  const toggle=()=>{
    el('section').hidden=!el('section').hidden
    el('#toggle').setAttribute('aria-expanded',String(!el('section').hidden))
  }
  el('#toggle').onclick=toggle
  const key=e=>{if(e.altKey && e.code==='KeyK' && !e.repeat){e.preventDefault();toggle()}}
  window.addEventListener('keydown',key)
  releaseKaraoke=()=>{
    window.removeEventListener('keydown',key)
    audio.onpause=audio.onended=audio.onerror=audio.onplay=null
    audio.pause()
    reset()
    ctx?.close()
    if(url)URL.revokeObjectURL(url)
    channel.close()
    host.remove()
  }
})
onScopeDispose(()=>releaseKaraoke?.())
