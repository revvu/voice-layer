# Records live Jev responses for JevWakeTests. Key from the Keychain; never printed or saved.
import json, subprocess, sys, time, urllib.request
key = subprocess.run(["security","find-generic-password","-s","Voice","-a","typesafe","-w"],capture_output=True,text=True,check=True).stdout.strip()
apps = {"com.example.heron": "Heron: date prints the current date and time; date +%A prints only the weekday.",
        "com.example.kestrel": "Kestrel: A shopping list, one item per line. show prints it; add ITEM... adds items; remove ITEM... removes items, named exactly as show prints them, all in one call."}
A="Is this a request to a voice assistant, asking it to act or answer now?"
B="Which app is this said to, to have it do something?"
N="None of these apps: not said to an app, or none of them can do it"
out = sys.argv[1]
for name, state in [("kestrel","Add milk to my shopping list."),("heron","What day of the week is it?"),("none","Can you pass me the remote?"),("low","We should add milk to the list later."),("chatter","So I was telling Sam about the zeppelin trip.")]:
    crit = dict(apps); crit["none"]=N
    body = {"model":"jev-latest","state":state,"questions":{"addressed":{"type":"noul","instructions":A},"app":{"type":"choice","instructions":B,"criteria":crit}}}
    req = urllib.request.Request("https://api.typesafe.ai/v1/systemone", data=json.dumps(body).encode(), headers={"Authorization":"Bearer "+key,"Content-Type":"application/json"})
    t=time.time(); data = urllib.request.urlopen(req).read(); dt=time.time()-t
    open(f"{out}/jev-{name}.json","wb").write(data+b"\n")
    print(name, f"{dt:.3f}s", data.decode())
