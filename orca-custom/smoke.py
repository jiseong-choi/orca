"""Launch a hidden window in an empty disposable profile. Never attach to a user's process."""
import os, subprocess,sys,tempfile,time,urllib.request,json
from pathlib import Path

def smoke(bundle):
    with tempfile.TemporaryDirectory() as root:
        profile=Path(root)/'profile'
        env=dict(HOME=root,PATH=os.environ['PATH'],USER=os.environ['USER'],TMPDIR=root,
          ORCA_E2E_HOME_DIR=root,ORCA_E2E_USER_DATA_DIR=str(profile),
          ORCA_BACKGROUND_LAUNCH='1',ORCA_E2E_HEADLESS='1')
        with open(Path(root)/'output','w') as log:
            app=subprocess.Popen([bundle/'Contents/MacOS/Orca','--use-mock-keychain','--password-store=basic',
              '--remote-debugging-port=0','--user-data-dir='+str(profile)],env=env,stdout=log,stderr=log)
            try:
                deadline=time.monotonic()+50
                while time.monotonic()<deadline and app.poll() is None:
                    time.sleep(.5)
                    try:
                        port=(profile/'DevToolsActivePort').read_text().splitlines()[0]
                        with urllib.request.urlopen('http://127.0.0.1:'+port+'/json/list',timeout=2) as response:
                            pages=json.load(response)
                        tab=next(p for p in pages if p['type']=='page' and 'index.html' in p['url'])
                    except (OSError,IndexError,StopIteration,ValueError):
                        continue
                    script="""const s=new WebSocket(process.argv[1]);s.onopen=()=>s.send(JSON.stringify({id:1,method:'Runtime.evaluate',params:{expression:'document.readyState==="complete" && document.body.innerText.length>50 && document.querySelectorAll("button").length>10',returnByValue:true}}));s.onmessage=e=>{if(JSON.parse(e.data).result?.result?.value===true)process.exit(0);process.exit(1)};setTimeout(()=>process.exit(1),3000)"""
                    if subprocess.run(['node','-e',script,tab['webSocketDebuggerUrl']],timeout=6).returncode==0:
                        print('OK: isolated desktop UI ready')
                        return
                raise RuntimeError('Desktop smoke test did not reach the workspace')
            finally:
                if app.poll() is None:app.terminate()
                try:app.wait(timeout=8)
                except subprocess.TimeoutExpired:app.kill();app.wait()
if __name__=='__main__':smoke(Path(sys.argv[1]).resolve())
