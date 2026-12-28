"""The Skirmish projector's slides: the original's focused/blurred pair for each Heroes map (decoded from the player's own
extracted files), and a matching pair made from our own preview picture for the Heroes 2 maps.
Also keeps the Heroes 2 preview pictures small (320 x 181): the 960 x 544 ones made the menus hitch."""
import json, sys
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter
PROJECT = Path(__file__).resolve().parents[1]
RESEARCH = PROJECT.parent / 'moh-heroes-research'
SIZE = (180, 202)
QUAD = [(1, 1), (179, 18), (179, 186), (3, 201)]  # the slide's corners inside its texture
OUT = PROJECT / 'assets/ui/original/frontend/slides'


def mask():
    big = Image.new('L', (SIZE[0] * 4, SIZE[1] * 4))
    ImageDraw.Draw(big).polygon([(x * 4, y * 4) for x, y in QUAD], fill=255)
    return big.resize(SIZE, Image.LANCZOS)


def coefficients(src, dst):
    """PIL perspective: maps output points dst back to input points src."""
    import numpy as np
    rows, right = [], []
    for (x, y), (u, v) in zip(dst, src):
        rows += [[x, y, 1, 0, 0, 0, -u * x, -u * y], [0, 0, 0, x, y, 1, -v * x, -v * y]]
        right += [u, v]
    return np.linalg.solve(np.array(rows, float), np.array(right, float)).tolist()


def main():
    sys.path.insert(0, str(RESEARCH))
    from recover_roster import decode_image
    OUT.mkdir(parents=True, exist_ok=True)
    art = RESEARCH / 'extracted/archives/gui/fecro.big'
    previews = json.loads((PROJECT / 'assets/ui/original/frontend/map_previews.json').read_text())
    done = []
    for folder in sorted((PROJECT / 'assets/maps').iterdir()):
        name = folder.name
        if name.startswith('2_') and name in previews:
            number = Path(previews[name]).stem[4:]
            for kind in 'fb':
                target = OUT / ('%s_%s.png' % (name, kind))
                decode_image((art / ('lvl%s%s.msh' % (kind, number))).read_bytes(), target)
                picture = Image.open(target).convert('RGBA')
                if kind == 'f':
                    # the block compression leaves a dotted edge
                    solid = Image.new('RGB', SIZE)
                    solid.paste(picture.convert('RGB'))
                    picture = solid.convert('RGBA')
                    picture.putalpha(mask())
                else:
                    import numpy as np
                    pixels = np.asarray(picture).astype(float)
                    solid = Image.fromarray((pixels[..., 3] > 127).astype('uint8') * 255)
                    weight = np.asarray(solid.filter(ImageFilter.GaussianBlur(3))).astype(float) / 255 + 1e-4
                    held = pixels[..., :3] * (pixels[..., 3:] > 127)
                    layers = [np.asarray(Image.fromarray(held[..., c].astype('uint8')).filter(ImageFilter.GaussianBlur(3))) / weight for c in range(3)]
                    picture = Image.fromarray(np.clip(np.dstack(layers), 0, 255).astype('uint8')).convert('RGBA')
                    picture.putalpha(mask().filter(ImageFilter.MinFilter(5)).filter(ImageFilter.GaussianBlur(3)))
                picture.save(target)
            done.append(name)
        elif name.startswith('h2_') and (folder / 'preview.png').is_file():
            preview = Image.open(folder / 'preview.png').convert('RGB')
            w, h = preview.size
            if w > 320:
                preview.resize((320, round(h * 320 / w)), Image.LANCZOS).save(folder / 'preview.png')
            side = min(w, round(h * 0.98))
            left = (w - side) // 2
            corners = [(left, 0), (left + side, 0), (left + side, h), (left, h)]
            sharp = preview.transform(SIZE, Image.PERSPECTIVE, coefficients(corners, QUAD), Image.BICUBIC).convert('RGBA')
            sharp.putalpha(mask())
            sharp.save(OUT / (name + '_f.png'))
            ground = Image.new('RGBA', SIZE, (0, 0, 0, 0))
            ground.paste(sharp, (0, 0))
            colour = sharp.convert('RGB').filter(ImageFilter.GaussianBlur(6))
            soft = mask().filter(ImageFilter.MinFilter(7)).filter(ImageFilter.GaussianBlur(3))
            blurred = colour.convert('RGBA')
            blurred.putalpha(soft)
            blurred.save(OUT / (name + '_b.png'))
            done.append(name)
    print(len(done), 'maps', done)


if __name__ == '__main__':
    main()
