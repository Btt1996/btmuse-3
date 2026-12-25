import os

base = 'lib'
bad = []
for dp, dn, fn in os.walk(base):
    for f in fn:
        if not f.endswith('.dart'):
            continue
        p = os.path.join(dp, f)
        s = open(p, encoding='utf-8', errors='replace').read()
        # Strip line comments, strings roughly for brace counting
        for a, b in ('{}', '()', '[]'):
            ca = s.count(a)
            cb = s.count(b)
            if abs(ca - cb) > 3:
                bad.append((p, a, ca, cb))
print('imbalanced:', len(bad))
for x in bad[:30]:
    print(x)
