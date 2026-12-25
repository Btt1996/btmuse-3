import glob
n=0
for f in glob.glob('/home/ahmed/Desktop/work/btmus-next/btmuse-3-4.0/flutter_app/test/*.dart'):
    s=open(f).read()
    if 'btsansfont' in s:
        open(f,'w').write(s.replace('btsansfont','btfontbeja'))
        n+=1
print('updated',n)
