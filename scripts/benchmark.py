#!/usr/bin/env python3
"""Measure cold process runs of identical integer work; no speed claims without data."""
import datetime, hashlib, json, pathlib, platform, re, resource, statistics, subprocess, sys
ROOT=pathlib.Path(__file__).resolve().parents[1]
subprocess.run(['zig','cc','-O1',str(ROOT/'benchmarks/native.c'),'-o',str(ROOT/'artifacts/native-benchmark')],check=True)
native=ROOT/'artifacts/native-benchmark';expected=subprocess.check_output([native])
def measure(command,expected_output=expected,repeats=7):
    timings=[];stats={};samples=[]
    for _ in range(repeats+1):
        before=resource.getrusage(resource.RUSAGE_CHILDREN);p=subprocess.run(command,capture_output=True,timeout=900);after=resource.getrusage(resource.RUSAGE_CHILDREN)
        elapsed=(after.ru_utime+after.ru_stime-before.ru_utime-before.ru_stime)*1e9 # CPU time: other work on the machine changes wall time far more.
        assert p.returncode==0 and p.stdout==expected_output,(command,p.returncode,p.stdout,p.stderr)
        stats={k:int(v) for k,v in re.findall(rb'(\w+)=(\d+)',p.stderr)}
        timings.append(elapsed/1e6);samples.append(stats)
    return {'median_cpu_ms':statistics.median(timings[1:]),'min_cpu_ms':min(timings[1:]),'stats':{k.decode():statistics.median([s[k] for s in samples[1:]]) for k in stats}}
results={'date':datetime.datetime.now().astimezone().isoformat(),'platform':platform.platform(),'machine':platform.machine(),'zig':subprocess.check_output(['zig','version'],text=True).strip(),'iterations':100000,'expected_stdout':expected.decode().strip(),'repetitions':7,'results':{}}
if platform.system()=='Darwin':results['cpu']=subprocess.check_output(['sysctl','-n','machdep.cpu.brand_string'],text=True).strip()
results['results']['native host']=measure([str(native)])
results['hello_process_cpu_ms']={}
for arch in ['x86_64','riscv64','aarch64']:
    hello=ROOT/'artifacts/guests'/arch/'hello'
    results['hello_process_cpu_ms'][arch]=measure([str(ROOT/'zig-out/bin/universe'),str(hello)],b'Hello from foreign Linux machine code!\n')['median_cpu_ms']
    path=ROOT/'artifacts/guests'/arch/'benchmark'
    for mode in (['interpreter','jit'] if platform.machine() in ['aarch64','arm64'] else ['interpreter']):
        command=[str(ROOT/'zig-out/bin/universe'),'--stats']
        if mode=='jit':command+=['--jit']
        command.append(str(path));results['results'][arch+' '+mode]=measure(command)
# Real programs from public images; pass --images because the first run downloads them.
IMAGES=[('Python 3.13: JSON and SHA-256 of 5,000 numbers','python:3.13-alpine',['python','-c','import json,hashlib; print(hashlib.sha256(json.dumps(list(range(5000))).encode()).hexdigest())'],(hashlib.sha256(json.dumps(list(range(5000))).encode()).hexdigest()+'\n').encode()),
    ('Bash 5.2: 20,000 additions in a loop','debian:stable-slim',['bash','-c','for ((i=0;i<20000;i++)); do ((s+=i)); done; echo $s'],b'199990000\n'),
    ('Node.js 22: start, sort and print','node:22-alpine',['node','-e','console.log([3,1,2].sort().join())'],b'1,2,3\n')]
results['images']={}
if '--images' in sys.argv:
    universe=str(ROOT/'zig-out/bin/universe')
    for title,image,command,output in IMAGES:
        subprocess.run([universe,'run',image,*command],check=True,stdout=subprocess.DEVNULL)
        results['images'][title]={mode:measure([universe,'run','--stats','-q',flag,image,*command],output,3) for mode,flag in [('interpreter','--no-jit'),('jit','--jit')]}
(ROOT/'artifacts/benchmark.json').write_text(json.dumps(results,indent=2)+'\n')
lines=['# Local benchmark evidence','',f"Measured {results['date']} on {results.get('cpu',results['machine'])}, {results['platform']}; Zig {results['zig']}, runtime ReleaseSafe, guest/native C `-O1`.",'','100,000 iterations of the same 64-bit xorshift-and-sum C workload. All outputs equal `'+results['expected_stdout']+'`. Each measurement starts a new process. One warm-up run is discarded; the median uses seven runs. Runtime statistics also use seven-run medians. CPU time (user and system) includes startup, guest loading, JIT compilation, execution and shutdown. Guest machine code differs between architectures.','', '| Execution | Median CPU ms | Instructions | JIT compile ms | Cached block hits |','|---|---:|---:|---:|---:|']
for name,data in results['results'].items():
    s=data['stats'];lines.append(f"| {name} | {data['median_cpu_ms']:.3f} | {s.get('instructions','—')} | {s.get('jit_compile_ns',0)/1e6:.3f} | {s.get('jit_cache_hits','—')} |")
lines+=['', '| Runtime | Instructions per CPU second | Guest mapped KiB | JIT code KiB |', '|---|---:|---:|---:|']
for name,data in results['results'].items():
    s=data['stats']
    if not s:continue
    lines.append(f"| {name} | {s['instructions']/data['median_cpu_ms']*1000:.0f} | {s['guest_memory_bytes']/1024:.0f} | {s.get('jit_code_bytes',0)/1024:.0f} |")
lines+=['', 'Hello World cold process medians (startup + loading + trivial execution + shutdown): '+', '.join(f"{arch} {ms:.3f} ms" for arch,ms in results['hello_process_cpu_ms'].items())+'. This is an end-to-end startup baseline, not an isolated loader timer.']
lines+=['','Native runs the same C algorithm compiled for the actual host OS/CPU and uses host libc for output. It is an algorithm baseline, not native execution of the foreign ELF on this Mac. The JIT translates blocks as they become hot and calls the interpreter for operations it has no native form for. The loop numbers describe this microbenchmark only.','', 'JIT `compile_ns` includes decoding and cache setup. `guest_memory_bytes` is mapped guest backing storage, not host RSS. JIT code cache size is allocated host pages. No peak-RSS or whole-ISA throughput claim is made.','', 'Reproduce: `./scripts/check.sh && python3 scripts/benchmark.py`. Raw JSON is written to ignored `artifacts/benchmark.json`.']
if results['images']:
    lines+=['','## Programs from public container images','','x86-64 images on the same Mac, cached beforehand. CPU time of the whole command, median of three runs after one warm-up.','','| Program | Interpreter s | JIT s | Instructions |','|---|---:|---:|---:|']
    for title,modes in results['images'].items():
        lines.append(f"| {title} | {modes['interpreter']['median_cpu_ms']/1000:.2f} | {modes['jit']['median_cpu_ms']/1000:.2f} | {modes['jit']['stats']['instructions']/1e6:.0f} M |")
lines+=['','Reproduce: `./scripts/check.sh && python3 scripts/benchmark.py --images`. Raw JSON is written to ignored `artifacts/benchmark.json`.']
(ROOT/'benchmarks/results.md').write_text('\n'.join(lines)+'\n');print('\n'.join(lines))
