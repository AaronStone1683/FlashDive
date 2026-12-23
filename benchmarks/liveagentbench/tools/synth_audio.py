"""Generate fixed local speech files; never play audio or download voices."""
import hashlib,json,subprocess,wave
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
VOICE='Tingting'

def main():
    installed=subprocess.run(['/usr/bin/say','-v','?'],capture_output=True,text=True,check=True).stdout
    if not any(x.startswith(VOICE+' ') for x in installed.splitlines()):raise RuntimeError('Required voice is not installed; no downloads attempted')
    assets={};provenance=[]
    for path in sorted((ROOT/'tasks').glob('*.json')):
        task=json.loads(path.read_text())
        for clip in task.get('audio_script',[]):
            dest=ROOT/'fixtures'/clip['url'].lstrip('/');dest.parent.mkdir(parents=True,exist_ok=True)
            available=(clip['end_seconds']-clip['start_seconds'])*1000
            for rate in (200,240,280):
                cmd=['/usr/bin/say','-v',VOICE,'-r',str(rate),'--file-format=WAVE','--data-format=LEI16@22050','-o',str(dest),clip['text']]
                subprocess.run(cmd,capture_output=True,check=True,timeout=30)
                with wave.open(str(dest),'rb') as f:
                    duration=1000*f.getnframes()/f.getframerate();raw=f.readframes(f.getnframes());channels=f.getnchannels();width=f.getsampwidth()
                if 0<duration<=available:break
            else:raise RuntimeError('Speech does not fit declared slot: '+clip['id'])
            if not any(raw) or width!=2:raise RuntimeError('Invalid/empty PCM voice file')
            entry={'sha256':hashlib.sha256(dest.read_bytes()).hexdigest(),'duration_ms':duration,'path':str(dest.relative_to(ROOT)),'sample_width':width,'channels':channels}
            assets[clip['id']]=entry;assets[f"{task['id']}:{clip['id']}"]=entry;provenance.append({'task':task['id'],'clip':clip['id'],'text':clip['text'],'voice':VOICE,'rate':rate,**entry})
    result={'audio_assets':assets,'audio_provenance':provenance,'audio_playback_verified':False,'note':'Offline synthesis verified, not evidence of playback or product audio ingestion.'}
    (ROOT/'fixtures/audio/manifest.json').write_text(json.dumps(result,ensure_ascii=False,indent=2))
    print(json.dumps({'clips':len(provenance),'voice':VOICE,'played':False},ensure_ascii=False))
if __name__=='__main__':main()
