"""Both bakes for all maps (or the named ones), several maps at a time: python tools/bake_maps.py [--jobs 6] [map ...]"""
from concurrent.futures import ThreadPoolExecutor
import argparse,subprocess,sys,time
from bake_map_visibility import ROOT,validate_all as visible
from bake_map_runtime import validate_all as runtime

def bake(map_id):
    began=time.monotonic(); said=[]
    for tool in ('bake_map_visibility.py','bake_map_runtime.py'):
        run=subprocess.run([sys.executable,'-B',str(ROOT/'tools'/tool),'--part','--map',map_id],cwd=ROOT,capture_output=True,text=True)
        said.append((run.stdout.strip().splitlines() or [''])[-1] if run.returncode==0 else 'FAILED '+(run.stderr.strip().splitlines() or ['?'])[-1])
        if run.returncode: break
    return map_id,round(time.monotonic()-began),said

def main():
    args=argparse.ArgumentParser(description=__doc__); args.add_argument('--jobs',type=int,default=6); args.add_argument('maps',nargs='*'); args=args.parse_args()
    from import_project import main as import_project
    import_project()
    maps=args.maps or [p.parent.name for p in sorted((ROOT/'assets/maps').glob('*/scenery.glb'))]; bad=False
    with ThreadPoolExecutor(args.jobs) as pool:
        for map_id,seconds,said in pool.map(bake,maps): bad|='FAILED' in said[-1]; print(map_id,f'{seconds}s',*said,sep='  ',flush=True)
    if not bad and not args.maps: print('Validated',visible(),'visibility and',runtime(),'runtime bakes')
    return int(bad)
if __name__=='__main__': sys.exit(main())
