import runpy
aggregate = runpy.run_path("tools/history.py")["aggregate"]
now = 10*86400
data = {"series":{"t":[(now-90000)*1000,now*1000],"sold":[1,3],"value":[100,600]},
        "daily":{"f":["d","vol","listed","hours"],"rows":[[i*86400000,i-3,800,24] for i in range(3,11)]}}
r = aggregate(data,now)
assert r["day"]==200 and r["week"]==175 and r["sold"]==3 and r["counts"]==list(range(7))
data["daily"]["rows"][1][3]=22
data["series"]["sold"]=[None,None]
r=aggregate(data,now)
assert r["sold"] is None and r["counts"][1] is None and r["week"] is None
print("TK weighted prices, complete UTC days, missing vs zero passed")
