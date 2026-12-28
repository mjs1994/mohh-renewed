"""Assign original Player Options portraits and weapon icons to recovered assets."""
import json
from pathlib import Path

PROJECT=Path(__file__).resolve().parent.parent/'MOH-Heroes-Homebrew'
PORTRAITS={
 'MAjoeGriffen':0,'MAredBallExpress':1,'MAgunnyPearlHarbor':2,'MAunderwear':3,
 'MAranger':4,'MASeaman':5,'MBcommando':6,'MAofficer':7,'MApilot':8,
 'MGpanzerfaustNemesis':9,'MAdaleDye':10,'MBplaneCrew':11,'MAparatrooper':12,
 'MAairborne':13,'MAinfantry':14,'MRpartisanB':15,'MAgunnyRolledPants':16,'MAoss':17,
 'MGgermanInfantry':128,'MGdesertInfantry':129,'MGKriegsmarine':130,
 'MGwermachtGeneralNemesis':131,'MGofficerVonCool':132,'MGlongJohn':133,
 'MGsecretFacilityInfantry':135,'MGsecretFacilityOfficer':136,'MRpartisanPrisoner':137,
 'MGspy':138,'MGengle':139,'MRinfantry':140,'MGinfantryWinter':141,
 'MGfieldMarshallLow':142,'MGcampCommandant':143,'MGssElite':144,'MGssOfficer':145}
LABELS=['Marine','US Infantry','Navy Gunner','US Underwear','Army Ranger','Navy Crewman',
 'Commando','US Infantry','Allied Pilot','Commander','Sergeant','US Pilot','Paratrooper',
 'Airborne','US Infantry','Snow Infantry','US Gunner','OSS Operative']
AXIS=['German Infantry','Desert Infantry','Kriegsmarine','German General','German Officer',
 'German Pajamas','German Infantry','Facility Infantry','SS Police','German Runner',
 'Secret Police','Special Forces','German Infantry','Snow Soldier','German General',
 'Field Marshall','SS Operative','SS Elite Officer']
ICONS={'PISTOL_45auto_gun_geo':0,'smg_thompson_gun_geo':1,'mg_bar_gun_geo':2,
 'rifle_m1_gun_geo':3,'rifle_enfieldScoped_gun_geo':4,'rifle_shotgun_gun_geo':5,
 'misc_M1bazooka_gun_geo':6,'pistol_p08_gun_geo':128,'smg_mp40_gun_geo':129,
 'mg_stg_gun_geo':130,'rifle_karabiner_gun_geo':131,'rifle_gewehrScoped_gun_geo':132,
 'misc_panzerschrek_gun_geo':134}

def main():
    path=PROJECT/'assets/characters/catalog.json';skins=json.loads(path.read_text())
    for skin in skins:
        ident=PORTRAITS[skin['id']]
        skin.update(portrait=f'res://assets/ui/original/ufrm{ident}.png',uniform_id=ident,
                    name=LABELS[ident] if ident<128 else AXIS[ident-128],
                    faction='Allied' if ident<128 else 'Axis')
    skins.sort(key=lambda s:s['uniform_id']);path.write_text(json.dumps(skins,indent=2))
    path=PROJECT/'assets/weapons/catalog.json';weapons=json.loads(path.read_text())
    for weapon in weapons:
        weapon.pop('icon',None)
        if weapon['id'] in ICONS:weapon['icon']=f'res://assets/ui/original/wepn{ICONS[weapon["id"]]}.png'
    path.write_text(json.dumps(weapons,indent=2))

if __name__=='__main__':main()
