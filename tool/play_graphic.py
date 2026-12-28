from PIL import Image,ImageDraw,ImageFont
from pathlib import Path
p=Path('store/play'); p.mkdir(parents=True,exist_ok=True)
logo=Image.open('assets/icon/icon.png').convert('RGBA')
icon=Image.new('RGBA',(512,512),'#ffffff')
logo.thumbnail((512,512),Image.Resampling.LANCZOS)
icon.alpha_composite(logo,((512-logo.width)//2,(512-logo.height)//2))
icon.save(p/'icon.png')
im=Image.new('RGB',(1024,500),'#edf8f6')
d=ImageDraw.Draw(im)
d.rounded_rectangle((25,25,999,475),radius=34,fill='#ffffff')
d.rounded_rectangle((65,90,380,405),radius=42,fill='#0f766e')
logo=icon.resize((270,270),Image.Resampling.LANCZOS)
im.paste(logo,(88,113),logo)
bold='/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf'
reg='/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf'
d.text((425,110),'INJAZ',font=ImageFont.truetype(bold,73),fill='#145a52')
d.text((430,217),'Plan your day.',font=ImageFont.truetype(reg,38),fill='#264e4c')
d.text((430,271),'Capture your ideas.',font=ImageFont.truetype(reg,38),fill='#264e4c')
d.text((430,357),'Your offline workspace',font=ImageFont.truetype(reg,26),fill='#2a766a')
im.save(p/'feature-graphic.png')
for file in sorted(p.glob('0*.png')):
    assert Image.open(file).size==(1080,1920),f'Unexpected screenshot size: {file}'
