import sys, pymysql
host, user, pw, db, query = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5]
conn = pymysql.connect(host=host, user=user, password=pw, database=db, connect_timeout=8)
cur = conn.cursor(); cur.execute(query)
cols = [d[0] for d in cur.description] if cur.description else []
if cols: print("|".join(cols))
for r in cur.fetchall():
    print("|".join("" if x is None else str(x) for x in r))
cur.close(); conn.close()
