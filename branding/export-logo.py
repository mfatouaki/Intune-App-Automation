from pathlib import Path
from PIL import Image, ImageDraw

dest = Path('Intune-Update-Script/branding')
dest.mkdir(parents=True, exist_ok=True)
scale = 4
im = Image.new('RGBA', (512*scale, 512*scale), (0, 0, 0, 0))
draw = ImageDraw.Draw(im)
shapes = [
 ('#3478F6', [(80,150),(255,48),(368,112),(200,210),(200,318),(284,367),(284,470),(80,350)]),
 ('#93B9FF', [(368,145),(432,182),(432,352),(284,438),(284,302),(240,277),(240,238)]),
 ('#E6EDF5', [(200,258),(264,220),(327,257),(284,282),(284,365),(240,340),(240,282)])
]
for color, points in shapes:
    draw.polygon([(x*scale,y*scale) for x,y in points], fill=color)
im = im.resize((512,512), Image.Resampling.LANCZOS)
im.save(dest/'logo.png')
im.save(dest/'app.ico',format='ICO',sizes=[(16,16),(24,24),(32,32),(48,48),(64,64),(128,128),(256,256)])
for name, color in [('dark','#0F1722'),('light','#F4F7FB')]:
    bg=Image.new('RGBA',im.size,color)
    bg.alpha_composite(im)
    bg.resize((256,256),Image.Resampling.LANCZOS).convert('RGB').save('output/logo-final-on-'+name+'.png')
print('SVG-matched transparent logo and multi-resolution Windows ICO exported.')
