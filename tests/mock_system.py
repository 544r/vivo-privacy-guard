#!/usr/bin/env python3
"""Stateful test doubles. This is NEVER bundled into the APK assets."""
import copy, fcntl, json, os, shlex, sys
from pathlib import Path

root=Path(os.environ['VG_MODEL'])
lock=(root/'model.lock').open('a+')
fcntl.flock(lock,fcntl.LOCK_EX)
state=json.loads((root/'model.json').read_text())
name=Path(sys.argv[0]).name
args=sys.argv[1:]
state['calls'].append([name,*args])
rc=0
def save(): (root/'model.json').write_text(json.dumps(state))
def canonical(tokens):
    words=[]
    for i,word in enumerate(tokens):
        if i and tokens[i-1]=='--string': words.append('"'+word+'"')
        else: words.append(word)
    return ' '.join(words)
def ruleset(fam,table): return state['fw'][fam][table]
def show(data):
    for c in data:
        if c in ('INPUT','OUTPUT','FORWARD'): print('-P '+c+' ACCEPT')
        else: print('-N '+c)
        for rule in data[c]:
            # Android iptables expands an omitted REJECT mode when reading -S.
            if rule.endswith(' -j REJECT'):rule+=' --reject-with '+('icmp6' if name=='ip6tables' else 'icmp')+'-port-unreachable'
            print(rule)
def transaction(body,fam,check):
    global rc
    lines=body.strip().splitlines(); table=lines[0][1:]
    data=copy.deepcopy(ruleset(fam,table))
    for line in lines[1:]:
        if not line or line=='COMMIT': continue
        if line.startswith(':'):
            data.setdefault(line.split()[0][1:],[]); continue
        words=shlex.split(line); op,c=words[:2]
        if op=='-F': data[c]=[]
        elif op=='-X':
            if data[c] or any('-j '+c == r[-len('-j '+c):] for chain in data.values() for r in chain):
                raise RuntimeError('chain still referenced '+c)
            del data[c]
        elif op=='-D': data[c].remove(canonical(['-A',c,*words[2:]]))
        elif op=='-A': data[c].append(canonical(words))
        elif op=='-I': data[c].insert(int(words[2])-1,canonical(['-A',c,*words[3:]]))
        else: raise RuntimeError('unsupported '+line)
    if not check:
        fail=state.get('fail_commit')
        if fail==fam+':'+table:
            state['fail_commit']=None
            # Emulate a proxy changing its own rules while our operation runs.
            other=state['fw'][fam]['filter']
            other.setdefault('ASTERISK_NEW',[])
            other['OUTPUT'].append('-A OUTPUT -j ASTERISK_NEW')
            rc=1
        else: state['fw'][fam][table]=data

try:
    if name in ('iptables','ip6tables'):
        table=args[args.index('-t')+1]; data=ruleset(name,table)
        if '-S' in args:
            pos=args.index('-S')
            if len(args)>pos+1:
                chain=args[pos+1]
                if chain not in data: rc=1
                else: show({chain:data[chain]})
            else: show(data)
        else: raise RuntimeError('unsupported firewall command '+str(args))
    elif name in ('iptables-restore','ip6tables-restore'):
        body=sys.stdin.read();state['plans'].append({'tool':name,'test':'--test' in args,'body':body})
        transaction(body,name.replace('-restore',''),'--test' in args)
    elif name=='pm':
        if args[:3]==['list','packages','-U']:
            for pkg,uid in state['uids'].items():print('package:'+pkg+' uid:'+str(uid))
        elif args[0] in ('disable','enable','default-state'):
            comp=args[-1]
            if state.get('deny_component')==comp:print('denied');rc=1
            else:state['components'][comp]={'disable':'disabled','enable':'enabled','default-state':'default'}[args[0]];print('updated')
        else:raise RuntimeError('unsupported pm '+str(args))
    elif name=='dumpsys':
        pkg=args[-1]
        if pkg in state['uids']:
            print('  User 0: installed=true enabled=0')
            for kind in ('disabled','enabled'):
                print('    '+kind+'Components:')
                for comp,val in state['components'].items():
                    if val==kind and comp.startswith(pkg+'/'):print('      '+comp.split('/')[1])
        else: rc=1
    elif name=='settings':
        action,ns=args[:2]
        key=args[2] if len(args)>2 else '';k=ns+':'+key
        if action=='list':
            if state.get('deny_settings_list')==ns:rc=1
            else:
                for setting,value in state['settings'].items():
                    if setting.startswith(ns+':'):print(setting.split(':',1)[1]+'='+value)
        elif action=='get':print(state['settings'].get(k,'null'))
        elif action=='put':
            if state.get('deny_setting')==k:print('denied');rc=1
            elif state.get('ignore_setting')!=k:state['settings'][k]=args[3]
        elif action=='delete':state['settings'].pop(k,None)
        else:raise RuntimeError('settings command')
    elif name=='ps':print('PID ARGS')
    else:raise RuntimeError('unknown tool '+name)
except Exception as exc:
    print(str(exc),file=sys.stderr);rc=2
save(); sys.exit(rc)
