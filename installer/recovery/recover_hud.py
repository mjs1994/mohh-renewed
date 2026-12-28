"""Recover original HUD texture resources without altering original files."""
import json,re
from recover_roster import ROOT,PROJECT,SOURCE,decode_image
from str_assets import Stream

def main():
    stream=Stream(SOURCE/'data/2/2_285/level_a.str');out=PROJECT/'assets/ui/hud';out.mkdir(exist_ok=True);items=[]
    for r in stream.records:
        b=stream.blob(r)
        if not b or not b.startswith(b'SHPM'):continue
        tag=b[16:20].decode('ascii','replace')
        if tag not in ['comp','heat','heal','ammo','clip','gren','cros','stan','spri','play','hud_','Bull','csa_','time']:continue
        name=re.sub(r'[^A-Za-z0-9_]','_',tag)+'_%08x'%r['key'];path=out/(name+'.png')
        info=decode_image(b,path);items.append({'tag':tag,'key':r['key'],'path':'res://'+path.relative_to(PROJECT).as_posix(),**info})
    (out/'catalog.json').write_text(json.dumps(items,indent=2));print('HUD',len(items))
    extra=json.loads((ROOT/'extracted/bridge_extra_textures/manifest.json').read_text())
    sheets={
      'hud':[(x['tag']+'_%08x'%x['key'],str(PROJECT/x['path'].removeprefix('res://'))) for x in items],
      'extra':[(x['tag'],str(ROOT/'extracted/bridge_extra_textures'/x['png'])) for x in extra]}
    used=json.loads((PROJECT/'assets/maps/2_285/scenery.recovery.json').read_text())['textures']
    original=json.loads((ROOT/'extracted/map_textures/2_285/manifest.json').read_text())
    sheets['unused']=[(x['tag'],str(ROOT/'extracted/map_textures/2_285'/x['png'])) for x in original if x['tag'] not in used]
    (PROJECT/'logs/texture_sheets.json').write_text(json.dumps(sheets))

if __name__=='__main__':main()
