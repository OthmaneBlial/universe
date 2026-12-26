#!/usr/bin/env python3
"""Real ELF execution, output/status/side-effect and malformed-input checks."""
import fcntl, os, pathlib, platform, struct, subprocess, tempfile, time
ROOT=pathlib.Path(__file__).resolve().parents[1]
RUNTIME=ROOT/'zig-out/bin/universe'
def run(args, code=0, stdout=None, stderr=None, input=None, cwd=None):
    p=subprocess.run([str(RUNTIME),*map(str,args)],input=input,capture_output=True,timeout=20,cwd=cwd)
    assert p.returncode==code,(args,p.returncode,p.stdout,p.stderr)
    if stdout is not None:assert p.stdout==stdout,(args,p.stdout)
    if stderr is not None:assert stderr in p.stderr,(args,p.stderr)
    return p
def pe_offset(data, rva):
    pe=struct.unpack_from('<I',data,60)[0]
    sections=pe+24+struct.unpack_from('<H',data,pe+20)[0]
    for n in range(struct.unpack_from('<H',data,pe+6)[0]):
        address,size,offset=struct.unpack_from('<III',data,sections+n*40+12)
        if address<=rva<address+size:return offset+rva-address
    raise AssertionError('RVA not backed by fixture file')
def pe_directory(data, index):
    optional=struct.unpack_from('<I',data,60)[0]+24
    return struct.unpack_from('<II',data,optional+112+index*8)
for arch in ['x86_64','riscv64','aarch64','riscv64/compressed']:
    guests=ROOT/'artifacts/guests'/arch
    run([guests/'hello'],stdout=b'Hello from foreign Linux machine code!\n')
    pie=(guests/'hello-pie').read_bytes()
    assert struct.unpack_from('<H',pie,16)[0]==3,'PIE fixture must be ET_DYN'
    run([guests/'hello-pie'],stdout=b'Hello from foreign Linux machine code!\n')
    run([guests/'compute'],stdout=b'compute: ok\n')
    run([guests/'echo'],code=37,stdout=b'input from host\n',stderr=b'guest stderr\n',input=b'input from host\n')
    run([guests/'system'],stdout=b'system: ok\n')
    with tempfile.TemporaryDirectory(prefix='universe-devices-') as root:
        for engine in [[]]+([['--jit']] if platform.machine() in ['arm64','aarch64'] else []):
            run([*engine,'--sysroot',root,guests/'devices'],stdout=b'devices: null, zero, stat, vectors, flags, private maps and fork ok\n')
            assert not list(pathlib.Path(root).iterdir()),'Virtual devices created native sysroot entries'
    for engine in [[]]+([['--jit']] if platform.machine() in ['arm64','aarch64'] else []):
        for scenario in ['s','p','r','n','f','i','a','k','q']:
            output=(b'signals: mask, coalescing, siginfo, alternate stack and edited ucontext ok\n' if scenario=='s' else
                    b'signals: automatic child reaping ok\n' if scenario in ['i','a'] else
                    b'signals: interrupted wait, child notification and exit status ok\n')
            run([*engine,guests/'signals',scenario],stdout=output)
        before=time.monotonic()
        blocked=run([*engine,'--stats','--timeout-ms','30','--max-instructions','1000000000000',guests/'signals','b'],code=125,stdout=b'',stderr=b'ExecutionTimeout')
        assert b'\ninstructions=' in blocked.stderr and time.monotonic()-before<1,'Signal suspension blocked runtime deadline checks'
    if arch!='riscv64/compressed':
        pthread_output=b'pthread: TLS, mutex, condition wait, joins and shared total=12000 ok\npthread: CPU preemption, reused slots, TLS and timed condition wait ok\npthread: scheduler sleeps and timed wakeups ok\npthread: pipe blocking, backpressure, exact 32769 bytes and EOF ok\n'
        run([guests/'pthread'],stdout=pthread_output)
        blocked=run(['--stats','--timeout-ms','30','--max-instructions','1000000000000',guests/'pthread','blocked'],code=125,stdout=b'',stderr=b'ExecutionTimeout')
        assert b'\ninstructions=' in blocked.stderr,blocked.stderr
        limited=run(['--stats','--max-instructions','50000',guests/'pthread'],code=125,stdout=b'',stderr=b'InstructionLimit')
        assert b'\ninstructions=50000 syscalls=' in limited.stderr,limited.stderr
        before=time.monotonic()
        run(['--timeout-ms','30','--max-instructions','1000000000000',guests/'pthread','sleeping'],code=125,stdout=b'',stderr=b'ExecutionTimeout')
        assert time.monotonic()-before<1,'A sleeping guest blocked runtime deadline checks'
        if platform.machine() in ['arm64','aarch64']:
            run(['--jit',guests/'pthread'],stdout=pthread_output)
            blocked=run(['--jit','--stats','--timeout-ms','30','--max-instructions','1000000000000',guests/'pthread','blocked'],code=125,stdout=b'',stderr=b'ExecutionTimeout')
            assert b'\ninstructions=' in blocked.stderr and b'jit_blocks_compiled=' in blocked.stderr,blocked.stderr
            limited=run(['--jit','--stats','--max-instructions','50000',guests/'pthread'],code=125,stdout=b'',stderr=b'InstructionLimit')
            assert b'\ninstructions=50000 syscalls=' in limited.stderr and b'jit_blocks_compiled=' in limited.stderr,limited.stderr
            before=time.monotonic()
            run(['--jit','--timeout-ms','30','--max-instructions','1000000000000',guests/'pthread','sleeping'],code=125,stdout=b'',stderr=b'ExecutionTimeout')
            assert time.monotonic()-before<1,'A sleeping guest blocked JIT deadline checks'
    with tempfile.TemporaryDirectory() as tmp:
        fixture=guests/'filesystem-mutate'
        root=pathlib.Path(tmp)/'exec-root';(root/'bin').mkdir(parents=True)
        target='/bin/system-é🚀';(root/target[1:]).write_bytes((guests/'system').read_bytes());(root/target[1:]).chmod(0o755)
        (root/'bin/arguments').write_bytes((guests/'arguments').read_bytes());(root/'bin/arguments').chmod(0o755)
        (root/'bin/not-executable').write_bytes((guests/'system').read_bytes());(root/'bin/not-executable').chmod(0o644)
        (root/'bin/not-elf').write_bytes(b'not an ELF executable');(root/'bin/not-elf').chmod(0o755)
        foreign=bytearray((guests/'system').read_bytes());struct.pack_into('<H',foreign,18,183 if arch.startswith('x86_64') else 62)
        (root/'bin/foreign').write_bytes(foreign);(root/'bin/foreign').chmod(0o755)
        run([fixture],code=10,cwd=tmp)
        assert not (pathlib.Path(tmp)/'created').exists()
        modes=[[]]+([['--jit']] if platform.machine() in ['arm64','aarch64'] else [])
        for mode in modes:
            run([*mode,'--sysroot',root,guests/'system','exec-denied',target],stdout=b'exec denied: ok\n')
            run([*mode,'--allow-files','--sysroot',root,guests/'system','exec',target],stdout=b'exec: identity, argv, environment, auxiliary filename and descriptor state ok\nexec parent: reaped child and preserved private state ok\n')
            run([*mode,'--allow-files','--sysroot',root,guests/'system','exec-null','/bin/arguments'],stdout=b'argc=1\n')
            for path,error,extra in [(target,14,['argv-fault']),(target,14,['env-fault']),(target,14,['path-fault']),
                                     (target,7,['long-arg']),(target,7,['many-args']),('/bin/missing',2,[]),
                                     ('/bin/not-executable',13,[]),('/bin/not-elf',8,[]),('/bin/foreign',8,[]),('/bin',13,[])]:
                run([*mode,'--allow-files','--sysroot',root,guests/'system','exec-error',path,str(error),*extra],stdout=b'exec failure: rollback ok\n')
            before=time.monotonic()
            run([*mode,'--allow-files','--sysroot',root,'--timeout-ms','30','--max-instructions','1000000000000',guests/'system','exec-loop',target],code=125,stdout=b'',stderr=b'ExecutionTimeout')
            assert time.monotonic()-before<1,'Repeated image replacement reset or delayed the runtime deadline'
            limited=run([*mode,'--allow-files','--sysroot',root,'--stats','--timeout-ms','5000','--max-instructions','5000',guests/'system','exec-loop',target],code=125,stdout=b'',stderr=b'InstructionLimit')
            assert b'\ninstructions=5000 syscalls=' in limited.stderr,limited.stderr
            run([*mode,guests/'system','fork'],stdout=b'process: private memory, identity, masks, pipe bytes, EOF and wait status ok\n')
            before=time.monotonic()
            run([*mode,'--timeout-ms','30','--max-instructions','1000000000000',guests/'system','fork-blocked'],code=125,stdout=b'',stderr=b'ExecutionTimeout')
            assert time.monotonic()-before<1,'A waiting parent or spinning child blocked the shared runtime deadline'
            limited=run([*mode,'--stats','--timeout-ms','1000','--max-instructions','50000',guests/'system','fork-blocked'],code=125,stdout=b'',stderr=b'InstructionLimit')
            assert b'\ninstructions=50000 syscalls=' in limited.stderr,limited.stderr
            before=time.monotonic()
            run([*mode,'--timeout-ms','30','--max-instructions','1000000000000',guests/'system','blocked-pipe'],code=125,stdout=b'',stderr=b'ExecutionTimeout')
            assert time.monotonic()-before<1,'An empty pipe blocked runtime deadline checks'
            if arch=='x86_64':
                before=time.monotonic()
                run([*mode,'--timeout-ms','30','--max-instructions','1000000000000',guests/'system','polling-pipe'],code=125,stdout=b'',stderr=b'ExecutionTimeout')
                assert time.monotonic()-before<1,'Pipe poll blocked runtime deadline checks'
        for mode in modes:
            run([*mode,'--allow-files',fixture],stdout=b'filesystem mutation: ok\n',cwd=tmp)
            assert not (pathlib.Path(tmp)/'created').exists()
    with tempfile.TemporaryDirectory() as tmp:
        path=pathlib.Path(tmp)/'storage.bin';link=path.parent/'storage-link'
        path.write_bytes(b'abcdefgh');link.symlink_to(path.name)
        fixture=guests/'file-storage'
        run([fixture,path.name,link.name],code=2,cwd=tmp)
        assert path.read_bytes()==b'abcdefgh'
        for mode in modes:
            path.write_bytes(b'abcdefgh')
            run([*mode,'--allow-files',fixture,path.name,link.name],stdout=b'file storage: ok\n',cwd=tmp)
            assert path.read_bytes()==b'abXYZ'
            path.write_bytes(b'abcdefgh')
            run([*mode,'--allow-files','--sysroot',tmp,fixture,path.name,link.name],stdout=b'file storage: ok\n',cwd=tmp)
            assert path.read_bytes()==b'abXYZ'
            with path.open('r+b') as held:
                fcntl.lockf(held,fcntl.LOCK_EX|fcntl.LOCK_NB,4)
                run([*mode,'--allow-files',fixture,path.name,'lock'],stdout=b'lock conflict: ok\n',cwd=tmp)
    with tempfile.TemporaryDirectory() as tmp:
        path=pathlib.Path(tmp)/'duplicate.bin';fixture=guests/'file-duplicate'
        run([fixture,path.name],code=2,stdout=b'',cwd=tmp)
        assert not path.exists()
        for mode in modes:
            run([*mode,'--allow-files',fixture,path.name],stdout=b'file duplicate + guest identity: ok\n',cwd=tmp)
            assert path.read_bytes()==b'abcredirected\n'
            run([*mode,'--allow-files','--sysroot',tmp,fixture,path.name],stdout=b'file duplicate + guest identity: ok\n',cwd=tmp)
            assert path.read_bytes()==b'abcredirected\n'
    run(['--env','KEY=value',guests/'arguments','foo','bar'],stdout=b'argc=3\nfoo\nbar\nKEY=value\n')
    run([guests/'arguments','foo'],stdout=b'argc=2\nfoo\n')
    with tempfile.TemporaryDirectory() as tmp:
        path=pathlib.Path(tmp)/'guest.txt'
        run([guests/'files',path],code=2,stdout=b'')
        assert not path.exists()
        run(['--allow-files',guests/'files',path],stdout=b'guest file\n')
        assert path.read_bytes()==b'guest file\n'
        link=path.parent/'link';link.symlink_to(path.name)
        run(['--allow-files',guests/'files',link,'flags'],stdout=b'open flags: ok\n')
        link.unlink()
        run(['--allow-files','--sysroot',tmp,guests/'files','/sysroot-file.txt'],stdout=b'guest file\n')
        rooted=path.parent/'sysroot-file.txt'
        assert rooted.read_bytes()==b'guest file\n'
        rooted.unlink()
        mapped=path.parent/'mapped.bin'
        contents=b'A'*4096+b'mapped!'
        mapped.write_bytes(contents)
        run([guests/'mappings',mapped],code=77,stdout=b'')
        run(['--allow-files',guests/'mappings',mapped],stdout=b'mappings: ok\n')
        run(['--allow-files',guests/'mappings',mapped,'eof'],code=125,stderr=b'BusError')
        if platform.machine() in ['arm64','aarch64']:
            run(['--allow-files','--jit',guests/'mappings',mapped],stdout=b'mappings: ok\n')
        assert mapped.read_bytes()==contents
        mapped.unlink()
        (path.parent/'a').touch()
        listing=run(['--allow-files',guests/'directory',path.parent])
        assert set(listing.stdout.splitlines())=={b'.',b'..',b'guest.txt',b'a'}
    run(['trace',guests/'hello'],stdout=b'Hello from foreign Linux machine code!\n',stderr=b'syscall write(')
    run(['--max-instructions','1',guests/'compute'],code=125,stderr=b'InstructionLimit')
    run(['inspect',guests/'hello'],stderr=None)
    run(['inspect','--ir','--count','3',guests/'hello'])
    # Native differential checks are only possible on a matching Linux host.
    native=platform.system()=='Linux' and {'AMD64':'x86_64','arm64':'aarch64'}.get(platform.machine(),platform.machine())==arch.split('/')[0]
    if native:
        for program in ['hello','compute','system']:
            n=subprocess.run([guests/program],capture_output=True,timeout=20)
            u=run([guests/program]);assert (n.returncode,n.stdout,n.stderr)==(u.returncode,u.stdout,u.stderr)
    print(arch,': execution, syscall and memory checks passed',flush=True)

neon_left=bytes([0x01,0x7f,0x80,0xff,0x12,0x34,0x56,0x78,0x9a,0xbc,0xde,0xf0,0x55,0xaa,0x33,0xcc])
neon_right=bytes([0xff,0x01,0x80,0x7f,0x34,0x12,0x78,0x56,0xbc,0x9a,0xf0,0xde,0xaa,0x55,0xcc,0x33])
neon_expected=bytearray()
for operation in ['add','sub','equal','greater']:
    for element,active in [(1,8),(1,16),(2,8),(2,16),(4,8),(4,16),(8,16)]:
        result=bytearray(16)
        for offset in range(0,active,element):
            signed=operation=='greater'
            a=int.from_bytes(neon_left[offset:offset+element],'little',signed=signed)
            b=int.from_bytes(neon_right[offset:offset+element],'little',signed=signed)
            if operation in ['equal','greater']:
                value=(1 << (element*8))-1 if (a==b if operation=='equal' else a>b) else 0
            else:
                mask=(1 << (element*8))-1
                value=(a-b if operation=='sub' else a+b)&mask
            result[offset:offset+element]=value.to_bytes(element,'little')
        neon_expected.extend(result)
for operation in ['and','or','xor','bic','not']:
    for active in [8,16]:
        result=bytearray(16)
        for offset in range(active):
            a=neon_left[offset]
            b=neon_right[offset]
            result[offset]=a&b if operation in ['and','bic'] else a|b if operation=='or' else a^b if operation=='xor' else ~a&0xff
            if operation=='bic':result[offset]=a&~b&0xff
        neon_expected.extend(result)
for element,active in [(1,8),(1,16),(2,8),(2,16),(4,8),(4,16)]:
    result=bytearray(16)
    for offset in range(0,active,element):
        a=int.from_bytes(neon_left[offset:offset+element],'little')
        b=int.from_bytes(neon_right[offset:offset+element],'little')
        mask=(1 << (element*8))-1
        result[offset:offset+element]=((a*b)&mask).to_bytes(element,'little')
    neon_expected.extend(result)
neon_guest=ROOT/'artifacts/guests/aarch64/neon-arithmetic'
run([neon_guest],stdout=bytes(neon_expected))
if platform.machine() in ['arm64','aarch64']:
    run(['--jit',neon_guest],stdout=bytes(neon_expected))

run([ROOT/'artifacts/guests/x86_64/hello-asm'],stdout=b'Hello from x86-64 Linux!\n')
sse2_right=b''.join(b'\x01'+bytes(width-1) for width in (1,2,4,8) for _ in range(16//width))
sse2_left=bytes([0x80,0x7f,0x00,0xff]*4)
sse2_compare_right=bytes([0x7f,0x80,0xff,0x00]*4)
sse2_sat_left=bytes([0x7f,0x80,0x01,0xff]*4)
sse2_sat_right=bytes([0x01,0xff,0x7f,0x80]*4)
sse2_sat_words=struct.pack('<HHHH',0x7fff,0x8000,1,0xffff)*2
sse2_sat_word_right=struct.pack('<HHHH',1,0xffff,0x7fff,0x8000)*2
sse2_unpack_left=bytes(range(16))
sse2_unpack_right=bytes(range(0x80,0x90))
sse2_average_left=bytes([0,1,255,254,128,127,170,85]*2)
sse2_average_right=bytes([1,0,254,255,127,128,85,170]*2)
run([ROOT/'artifacts/guests/x86_64/sse2-arithmetic'],stdout=b'SSE2 arithmetic, unpack, average and SAD: ok\n',input=b'\xff'*16+sse2_right+sse2_left+sse2_compare_right+sse2_sat_left+sse2_sat_right+sse2_sat_words+sse2_sat_word_right+sse2_unpack_left+sse2_unpack_right+sse2_average_left+sse2_average_right)
sse2_mul_left=struct.pack('<8H',0x7fff,0x8000,0xffff,2,0x8000,0x8000,0xffff,0x0100)
sse2_mul_right=struct.pack('<8H',2,0xffff,2,0x8000,0x8000,0x8000,0xffff,0x0100)
run([ROOT/'artifacts/guests/x86_64/sse2-multiply'],stdout=b'SSE2 packed multiply: ok\n',input=sse2_mul_left+sse2_mul_right)
sse2_shift_data=struct.pack('<8H',0x8001,0x7fff,0xffff,0x1234,0x8000,0x0001,0x55aa,0xaa55)
sse2_byte_shifts=b''.join(bytes(n)+sse2_shift_data[:16-n]+sse2_shift_data[n:]+bytes(n) if n<16 else bytes(32) for n in range(256))
for shift in [0,1,15,16,17,31,32,63,64,65]:
    for engine in [[]]+([['--jit']] if platform.machine() in ['arm64','aarch64'] else []):
        run([*engine,ROOT/'artifacts/guests/x86_64/sse2-shift'],stdout=sse2_byte_shifts+b'SSE2 variable and byte shifts: ok\n',input=sse2_shift_data+struct.pack('<QQ',shift,0xffffffffffffffff))
sse2_pack_left=struct.pack('<4I',0x80000000,0xffff7fff,0xffff8000,0xffffffff)
sse2_pack_right=struct.pack('<4I',0,0x7fff,0x8000,0x7fffffff)
sse2_insert_values=struct.pack('<8H',0x1111,0x2222,0x3333,0x4444,0x5555,0x6666,0x7777,0x8888)
run([ROOT/'artifacts/guests/x86_64/sse2-pack'],stdout=b'SSE2 saturating pack and insert: ok\n',input=sse2_pack_left+sse2_pack_right+sse2_insert_values)
pshufb_data=bytes(range(16))
pshufb_control=bytes([0x0f,0x00,0x08,0x07,0x80,0x8f,0x10,0x1f,0x01,0x81,0x70,0x40,0xff,0x00,0x0f,0x84])
psign_data=bytes([1,0,0,0x80,0xff,0xff,0xff,0x7f,0xff,0xff,0xff,0xff,0x34,0x12,0x00,0x00])
psign_byte_control=bytes([0x80,0,1,0x7f,0xff,0,0x80,1,0x7f,0x80,0,0xff,1,0,0x7f,0x80])
psign_word_control=struct.pack('<8H',0x4000,0x8000,0x4000,0x7fff,0xffff,0x0100,0xff00,0x8001)
psign_dword_control=struct.pack('<4I',0x80000000,0,1,0x7fffffff)
maddubsw_data=bytes([0xff]*16)
maddubsw_control=bytes([127,127,128,128,127,0,128,0,127,128,0,255,1,0,127,128])
ssse3_input=pshufb_data+pshufb_control+psign_data+psign_byte_control+psign_word_control+psign_dword_control+maddubsw_data+maddubsw_control+b'\0'
run([ROOT/'artifacts/guests/x86_64/ssse3-shuffle'],stdout=b'SSSE3 byte shuffle, arithmetic and alignment: ok\n',input=ssse3_input)
misaligned_ssse3_input=bytearray(ssse3_input);misaligned_ssse3_input[-1]=1
run([ROOT/'artifacts/guests/x86_64/ssse3-shuffle'],code=125,stdout=b'',stderr=b'MisalignedMemory',input=misaligned_ssse3_input)
sse41_input=struct.pack('<4I',0x80000000,0xffffffff,0x7fffffff,0x40000000)+struct.pack('<4I',1,0x80000000,0x7fffffff,0x40000000)
left=sse41_input[:16];right=sse41_input[16:]
def mpsadbw(first,second,imm):
    start_first=(imm>>2&1)*4;start_second=(imm&3)*4
    return struct.pack('<8H',*(sum(abs(first[start_first+i+j]-second[start_second+j]) for j in range(4)) for i in range(8)))
transfers=(left[:7]+b'\xa5'+left[8:]+left[:4]+left[1:5]+left[8:]+struct.pack('<Q',0x0123456789abcdef)+left[8:])
transfers+=mpsadbw(left,right,2)+mpsadbw(left,sse41_input[1:17],0x85)
mask=bytes([0x80,0x00,0xff,0x80,0x80,0x00,0xff,0x7f,0x00,0xff,0x80,0x00,0x80,0x7f,0xff,0xff])
unaligned=sse41_input[1:17]
transfers+=bytes(right[i] if mask[i]&0x80 else left[i] for i in range(16))
transfers+=b''.join((unaligned if mask[lane*4+3]&0x80 else left)[lane*4:lane*4+4] for lane in range(4))
transfers+=b''.join((right if mask[lane*8+7]&0x80 else left)[lane*8:lane*8+8] for lane in range(2))
transfers+=struct.pack('<4I',struct.unpack_from('<I',left,0)[0],struct.unpack_from('<I',right,8)[0],0,struct.unpack_from('<I',left,12)[0])
transfers+=struct.pack('<4I',0,0,struct.unpack_from('<I',sse41_input,1)[0],struct.unpack_from('<I',left,12)[0])
transfers+=left
transfers+=struct.pack('<4I',0x40000000,0xc0000000,0x40000000,0xc0000000)
transfers+=struct.pack('<2Q',0x4000000000000000,0xbff0000000000000)
transfers+=struct.pack('<4I',0x40400000,0x40000000,0x40400000,0x40800000)
transfers+=struct.pack('<2Q',0xc000000000000000,0x4030000000000000)
transfers+=struct.pack('<4I',0x40000000,0xc0000000,0x40000000,0xc0000000)
transfers+=struct.pack('<4I',0,0,0,0)
transfers+=struct.pack('<2Q',0x4008000000000000,0x4008000000000000)
transfers+=struct.pack('<4I',0x7fc00001,0x80000000,0x7f800000,0xff800000)
transfers+=struct.pack('<QQBHQQ',struct.unpack_from('<Q',left,8)[0],0,right[15],struct.unpack_from('<H',left,12)[0],struct.unpack_from('<I',left,8)[0],struct.unpack_from('<Q',right,8)[0])
transfers+=struct.pack('<QI',struct.unpack_from('<I',left,12)[0],struct.unpack_from('<I',right,8)[0])
run([ROOT/'artifacts/guests/x86_64/sse4.1-integer'],stdout=transfers+b'SSE4.1 integer lanes, transfers, blends and flags: ok\n',input=sse41_input)
misaligned_sse41_input=bytearray(sse41_input);misaligned_sse41_input[31]|=1
run([ROOT/'artifacts/guests/x86_64/sse4.1-integer'],code=125,stdout=b'',stderr=b'MisalignedMemory',input=misaligned_sse41_input)
sse_fp=b''.join(struct.pack('<4f',*values) for values in [
    (6,12,20,30),(2,6,12,20),(8,27,64,125),(2,3,4,5),(2,3,4,5),
])
sse_fp+=b''.join(struct.pack('<2d',*values) for values in [
    (68,156),(60,132),(256,1728),(16,12),(8,12),
])
sse_fp+=b''.join(struct.pack('<4f',*values) for values in [
    (20,9,4,1),(12,9,4,1),(64,9,4,1),(4,9,4,1),(2,9,4,1),
])
sse_fp+=b''.join(struct.pack('<2d',*values) for values in [
    (68,144),(60,144),(256,144),(16,144),(2,144),
])
sse_fp+=b''.join(struct.pack('<4f',*values) for values in [
    (float('nan'),-5,-0.0,7),(float('nan'),-4,-0.0,7),
])
sse_fp+=b''.join(struct.pack('<2d',*values) for values in [
    (4,7),(64,7),
])
sse_fp+=b''.join(struct.pack('<4f',*values) for values in [
    (float('nan'),9,8,7),(float('nan'),9,8,7),
])
sse_fp+=b''.join(struct.pack('<2d',*values) for values in [
    (float('nan'),99),(float('nan'),99),
])
u32_true=0xffffffff
sse_fp+=b''.join(struct.pack('<4I',*(u32_true if value else 0 for value in truth)) for truth in [
    (1,0,0,1),(0,0,0,0),(1,0,0,1),(0,0,1,0),
    (0,1,1,0),(1,1,1,1),(0,1,1,0),(1,1,0,1),
])
u64_true=0xffffffffffffffff
sse_fp+=b''.join(struct.pack('<2Q',*(u64_true if value else 0 for value in truth)) for truth in [
    (1,0),(0,0),(1,0),(0,1),(0,1),(1,1),(0,1),(1,0),
])
sse_fp+=b''.join(struct.pack('<I3f',u32_true if value else 0,9,8,7) for value in [1,0,1,0,0,1,0,1])
sse_fp+=b''.join(struct.pack('<Qd',u64_true if value else 0,99) for value in [0,0,0,1,1,1,1,0])
sse_fp+=struct.pack('<4f',16777216,9,8,7)+struct.pack('<2d',9007199254740992,99)
sse_fp+=struct.pack('<4f',2.5,12,13,14)+struct.pack('<2d',2.5,99)
sse_fp+=struct.pack('<4f',2.5,0,0,0)+struct.pack('<2d',3.5,0)
sse_fp+=struct.pack('<4f',16777216,-3,-2147483648,2147483648)
sse_fp+=struct.pack('<4i',2,-2,-2147483648,-2147483648)
sse_fp+=struct.pack('<4i',2,-2,-2147483648,-2147483648)
sse_fp+=struct.pack('<2d',1.25,-2.5)
sse_fp+=struct.pack('<4f',16777216,-2.5,0,0)
sse_fp+=struct.pack('<4i',2,-2147483648,0,0)
sse_fp+=struct.pack('<4i',-2,-2147483648,0,0)
sse_fp+=struct.pack('<2d',16777217,-3)
sse_fp+=struct.pack('<2d',1.25,99)+struct.pack('<4f',16777216,12,13,14)
sse_fp+=struct.pack('<4f',1.25,1.25,99,99)+struct.pack('<4f',-2.5,-2.5,88,88)
sse_fp+=struct.pack('<2d',2.5,2.5)+bytes(range(0x10,0x20))
sse_fp+=struct.pack('<4f',3,7,30,70)+struct.pack('<2d',4,30.75)
sse_fp+=struct.pack('<4f',-1,-1,-10,-10)+struct.pack('<2d',-1,-10.25)
sse_fp+=struct.pack('<4f',-9,22,-27,44)+struct.pack('<2d',-8.75,23)
sse_fp+=bytes([0,1,0,0,0, 1,0,0,0,0, 0,0,0,0,0, 1,1,1,0,0])
sse_fp+=struct.pack('<8q',2,4,-2,4,-2147483648,-9223372036854775808,-2147483648,-9223372036854775808)
sse_fp+=struct.pack('<IIQQ',0x40200000,0xaabbccdd,0x4004000000000000,0x1122334455667788)
run([ROOT/'artifacts/guests/x86_64/sse-fp'],stdout=sse_fp+b'SSE scalar floating arithmetic, moves, comparisons and conversions: ok\n')
popcnt_flags=bytes([0,0,0,0,0, 0,0,0,0,0, 0,0,0,0,0, 0,1,0,0,0])
popcnt=struct.pack('<H',3)+struct.pack('<I',16)+struct.pack('<Q',3)+struct.pack('<I',0)+popcnt_flags
run([ROOT/'artifacts/guests/x86_64/popcnt'],stdout=popcnt+b'POPCNT widths and flags: ok\n')
bswap=struct.pack('<I',0x67452301)+struct.pack('<Q',0xefcdab8967452301)+struct.pack('<Q',0x44332211)+bytes([1,0,1,1,1])
run([ROOT/'artifacts/guests/x86_64/bswap'],stdout=bswap+b'BSWAP widths and extended registers: ok\n')
for mode in [[]]+([['--jit']] if platform.machine() in ['arm64','aarch64'] else []):
    run([*mode,ROOT/'artifacts/guests/x86_64/sse4.2-crc32c'],stdout=b'SSE4.2 CRC32C/PCMPGTQ widths, masks and flags: ok\n')
for mode in [[]]+([['--jit']] if platform.machine() in ['arm64','aarch64'] else []):
    atomic=ROOT/'artifacts/guests/riscv64/atomics'
    run([*mode,atomic],stdout=b'riscv atomics: ok\n')
    run([*mode,atomic,'misaligned'],code=125,stdout=b'',stderr=b'MisalignedMemory')
    run([*mode,'--max-instructions','1',atomic],code=125,stdout=b'',stderr=b'InstructionLimit')
    run([*mode,ROOT/'artifacts/guests/riscv64/floating'],stdout=b'riscv F/D CSR: ok\n')
with tempfile.TemporaryDirectory() as tmp:
    file=pathlib.Path(tmp)/'malformed'
    original=(ROOT/'artifacts/guests/x86_64/hello-asm').read_bytes()
    for content in [b'',b'\x7fELF',original[:63],original[:100]]:
        file.write_bytes(content);run([file],code=125,stderr=b'UNIVERSE:')
    for off,fmt,value in [(32,'Q',2**64-1),(56,'H',65535),(24,'Q',0)]:
        data=bytearray(original);struct.pack_into('<'+fmt,data,off,value);file.write_bytes(data);run([file],code=125)
    # Patch entry's actual file offset, not a fixed compiler-dependent location.
    entry=struct.unpack_from('<Q',original,24)[0];phoff=struct.unpack_from('<Q',original,32)[0];phnum=struct.unpack_from('<H',original,56)[0]
    for i in range(phnum):
        kind,flags,offset,address,_,filesz,memsz,align=struct.unpack_from('<IIQQQQQQ',original,phoff+56*i)
        if kind==1 and address<=entry<address+filesz:entry_offset=offset+entry-address;break
    for machine,expected in [(b'\x0f\x0b',b'UnsupportedInstruction'),(b'\x48\x31\xc0\x48\x8b\x00',b'UnmappedMemory'),(b'\x48\x31\xc0\xff\xe0',b'UnmappedMemory'),(b'\xb8\x0f\x27\x00\x00\x0f\x05',b'UnsupportedSyscall')]:
        data=bytearray(original);data[entry_offset:entry_offset+len(machine)]=machine;file.write_bytes(data);run([file],code=125,stderr=expected)
    machine=b'\x48\x89\xe7\xb9\xff\xff\xff\xff\x31\xc0\xf3\xaa'
    data=bytearray(original);data[entry_offset:entry_offset+len(machine)]=machine;file.write_bytes(data)
    run(['--max-instructions','10',file],code=125,stderr=b'InstructionLimit')
with tempfile.TemporaryDirectory() as tmp:
    fifo=pathlib.Path(tmp)/'binary.dll';os.mkfifo(fifo)
    run(['inspect',fifo],code=125,stdout=b'',stderr=b'UnsupportedBinaryFile')
    run(['inspect',tmp],code=125,stdout=b'',stderr=b'UnsupportedBinaryFile')
    if os.geteuid()!=0:
        denied=pathlib.Path(tmp)/'denied';denied.write_bytes(b'MZ');denied.chmod(0)
        try:run(['inspect',denied],code=125,stdout=b'',stderr=b'BinaryAccessDenied')
        finally:denied.chmod(0o600)
print('Malformed binaries and guest faults passed')

with tempfile.TemporaryDirectory() as tmp:
    root=pathlib.Path(tmp);(root/'lib').mkdir()
    program=root/'program';interpreter=root/'lib/ld-test.so'
    original=(ROOT/'artifacts/guests/x86_64/hello').read_bytes()
    def interpreted(name):
        data=bytearray(original);offset=len(data);data+=name
        phoff=struct.unpack_from('<Q',data,32)[0];phnum=struct.unpack_from('<H',data,56)[0]
        slot=next(i for i in range(phnum) if struct.unpack_from('<I',data,phoff+56*i)[0]==0x6474e551)
        struct.pack_into('<IIQQQQQQ',data,phoff+56*slot,3,4,offset,0,0,len(name),len(name),1)
        return data
    data=interpreted(b'/lib/ld-test.so\0');program.write_bytes(data);program.chmod(0o755)
    run([program],code=125,stderr=b'MissingSysroot')
    run(['--sysroot',root,program],code=125,stderr=b'FileAccessDenied')
    options=['--sysroot',root,'--allow-files']
    helper=ROOT/'artifacts/guests/x86_64/system'
    def exec_error(errno):
        for mode in [[]]+([['--jit']] if platform.machine() in ['arm64','aarch64'] else []):
            run([*mode,*options,helper,'exec-error','/program',str(errno)],stdout=b'exec failure: rollback ok\n')
    exec_error(2)
    # A distinct interpreter entry executes before the main program's entry.
    loader=bytearray((ROOT/'artifacts/guests/x86_64/hello-asm').read_bytes())
    struct.pack_into('<H',loader,16,3);interpreter.write_bytes(loader);interpreter.chmod(0o644)
    run([*options,program],stdout=b'Hello from x86-64 Linux!\n')
    exec_error(13)
    interpreter.chmod(0o755)
    for mode in [[]]+([['--jit']] if platform.machine() in ['arm64','aarch64'] else []):
        run([*mode,*options,helper,'exec-direct','/program'],stdout=b'Hello from x86-64 Linux!\n')
    interpreter.write_bytes((ROOT/'artifacts/guests/aarch64/hello').read_bytes())
    run([*options,program],code=125,stderr=b'ArchitectureMismatch')
    exec_error(8)
    interpreter.write_bytes(data)
    run([*options,program],code=125,stderr=b'RecursiveInterpreterUnsupported')
    exec_error(8)
    interpreter.write_bytes(b'\x7fELF')
    run([*options,program],code=125,stderr=b'TruncatedBinary')
    exec_error(8)
    program.write_bytes(interpreted(b'/lib/ld\0ignored\0'))
    run([*options,program],code=125,stderr=b'InvalidInterpreter')
    exec_error(8)
print('PIE, interpreter and exec handoffs, permission failures and malformed-interpreter rollback passed')

run(['debug',ROOT/'artifacts/guests/x86_64/hello-asm'],input=b'registers\nstep\nir\ncontinue\n',stderr=None)
for program,trace in [('artifacts/guests/x86_64/hello-asm',b'syscall write('),('artifacts/hello.exe',b'kernel32!WriteFile')]:
    run(['debug',ROOT/program],input=b'syscalls\nrun\nquit\n',stderr=trace)
run([ROOT/'artifacts/hello.exe'],stdout=b'Hello from Windows x86-64!\n')
run(['trace',ROOT/'artifacts/hello.exe'],stdout=b'Hello from Windows x86-64!\n',stderr=b'kernel32!WriteFile')
run([ROOT/'artifacts/windows-system.exe'],stdout=b'windows system: ok\n')
run([ROOT/'artifacts/windows-echo.exe'],stdout=b'Windows input\n',input=b'Windows input\n')
windows_process=ROOT/'artifacts/windows-process.exe'
windows_arguments=['','a b','a"b','tail\\','é🚀']
windows_line=('"'+str(windows_process)+'" "" "a b" "a\\"b" "tail\\\\" "é🚀"').encode()
windows_output=b'command A: '+windows_line+b'\ncommand W: '+windows_line+b'\nwindows process: ok\n'
windows_modes=[[]]+([['--jit']] if platform.machine() in ['arm64','aarch64'] else [])
unwind_program=ROOT/'artifacts/windows-unwind.exe'
for mode in windows_modes:
    run([*mode,unwind_program],stdout=b'windows unwind: compiler function table lookup and checked module identity ok\n')
    run([*mode,ROOT/'artifacts/windows-exception.exe'],stdout=b'result=42 cleanup=23154\nvalue/scalar/catch-all: 51 throws ok; nested cleanup=8796\n')
    run([*mode,'--max-instructions','70',ROOT/'artifacts/windows-exception.exe'],code=125,stdout=b'',stderr=b'InstructionLimit')
data=bytearray(unwind_program.read_bytes());table_rva,table_size=pe_directory(data,3)
assert table_size and table_size%12==0
table=pe_offset(data,table_rva);records=[struct.unpack_from('<III',data,table+n) for n in range(0,table_size,12)]
assert all(start<end and unwind%4==0 for start,end,unwind in records)
assert all(records[n-1][1]<=records[n][0] for n in range(1,len(records)))
with tempfile.TemporaryDirectory() as tmp:
    malformed=pathlib.Path(tmp)/'bad-unwind.exe'
    # Corrupt a later record: the lookup must validate the whole table before publishing a result.
    struct.pack_into('<I',data,table+table_size-8,records[-1][0])
    malformed.write_bytes(data)
    for mode in windows_modes:run([*mode,malformed],code=125,stdout=b'',stderr=b'InvalidWindowsFunctionTable')
sync_program=ROOT/'artifacts/windows-sync.exe'
sync_output=b'windows sync: shared events/semaphores, waits, recursive locks and virtual CPU clocks ok\n'
for mode in windows_modes:
    for grant in [[],['--allow-files']]:run([*mode,*grant,sync_program],stdout=sync_output)
    before=time.monotonic(); run([*mode,sync_program,'timed'],stdout=b'')
    assert time.monotonic()-before>=.04,'Finite Win32 wait must honor its real timeout'
    for argument in ['infinite','long-wait']:
        before=time.monotonic();run([*mode,'--timeout-ms','30','--max-instructions','1000000000000',sync_program,argument],code=125,stdout=b'',stderr=b'ExecutionTimeout')
        assert time.monotonic()-before<2,'Pending Win32 waits must respect the runtime deadline'
    run([*mode,sync_program,'bad-critical'],code=125,stdout=b'',stderr=b'WindowsCriticalSectionNotInitialized')
print('Windows synchronization: shared lifetimes, consume rules, recursive ownership and interruptible waits passed')
crt_program=ROOT/'artifacts/windows-crt.exe'
crt_output=b'BCA windows CRT: memory, argv/data, streams and nested/LIFO callbacks ok\n'
data=crt_program.read_bytes();descriptor=pe_offset(data,pe_directory(data,1)[0]);crt_symbols=set();crt_dlls=set()
while (name_rva:=struct.unpack_from('<I',data,descriptor+12)[0]):
    start=pe_offset(data,name_rva);dll=data[start:data.index(0,start)].lower();crt_dlls.add(dll)
    if dll==b'msvcrt.dll':
        cursor=pe_offset(data,struct.unpack_from('<I',data,descriptor)[0])
        while (item:=struct.unpack_from('<Q',data,cursor)[0]):
            assert not item>>63,'CRT fixture uses named imports'
            start=pe_offset(data,item)+2;crt_symbols.add(data[start:data.index(0,start)]);cursor+=8
    descriptor+=20
assert crt_dlls=={b'kernel32.dll',b'msvcrt.dll'},crt_dlls
assert {b'_iob',b'__initenv',b'_fmode',b'_commode',b'__getmainargs',b'malloc',b'memmove',b'fgetc',b'_initterm',b'_onexit',b'__dllonexit',b'_cexit',b'exit'}<=crt_symbols,crt_symbols
for mode in windows_modes:
    for grant in [[],['--allow-files']]:run([*mode,*grant,crt_program,'core',*windows_arguments],stdout=crt_output)
    run([*mode,crt_program,'text'],input=b'A\r\nB\rC\x1aZ',stdout=b'A\r\nB\rC')
    run([*mode,crt_program,'binary'],input=bytes(range(256))*40,stdout=bytes(range(256))*40)
    run([*mode,crt_program,'puts'],stdout=bytes(10 if n%17==0 else 120 for n in range(9000)).replace(b'\n',b'\r\n'))
    run([*mode,crt_program,'exit'],code=42,stdout=b'BCA')
    run([*mode,crt_program,'quick'],code=43,stdout=b'')
    for argument,error in [('wildcards',b'WindowsCrtWildcardExpansionUnsupported'),('newmode',b'WindowsCrtNewHandlerUnsupported'),('exception',b'WindowsExceptionHandlingUnsupported'),('rtti',b'WindowsCrtRttiUnsupported')]:
        run([*mode,crt_program,argument],code=125,stdout=b'',stderr=error)
print('Windows CRT: original argv, data imports, cross-page memory, byte streams and guest callbacks passed')
security_output=b'windows security: entropy, token rights, empty registry and explicit ACL limits ok\n'
for mode in windows_modes:
    for grant in [[],['--allow-files']]:run([*mode,*grant,ROOT/'artifacts/windows-security.exe'],stdout=security_output)
for grant,error in [([],b'5'),(['--allow-files'],b'32')]:
    trace=run(['--syscalls',*grant,ROOT/'artifacts/windows-security.exe'],stdout=security_output,stderr=b'advapi32!SystemFunction036').stderr
    for api in [b'GetFileSecurityW',b'SetFileSecurityW']:
        assert b'advapi32!'+api+b' = 0x0\nkernel32!GetLastError = 0x'+error+b'\n' in trace,trace
windows_text=ROOT/'artifacts/windows-text.exe'
text_output=b'windows text: Unicode units, pointer/character forms and DBCS navigation ok\n'
for mode in windows_modes:
    run([*mode,windows_text],stdout=text_output)
    run([*mode,windows_text,'bad-flags'],code=125,stdout=b'',stderr=b'UnsupportedWindowsCharPrevFlags')
    run([*mode,windows_text,'bad-cursor'],code=125,stdout=b'',stderr=b'InvalidWindowsStringCursor')
run(['--syscalls',windows_text],stdout=text_output,stderr=b'user32!CharUpperW')
automation_output=b'windows automation: named/ordinal imports, BSTR ownership and variants ok\n'
for filename,ordinal in [('windows-automation.exe',False),('windows-automation-ordinal.exe',True)]:
    program=ROOT/'artifacts'/filename;data=program.read_bytes()
    imports,_=pe_directory(data,1);descriptor=pe_offset(data,imports);symbols=[];dlls=set();lookup_offset=None
    while struct.unpack_from('<I',data,descriptor+12)[0]:
        name_rva=struct.unpack_from('<I',data,descriptor+12)[0];start=pe_offset(data,name_rva)
        dll=data[start:data.index(0,start)]
        dlls.add(dll.lower())
        if dll.lower()==b'oleaut32.dll':
            lookup_offset=pe_offset(data,struct.unpack_from('<I',data,descriptor)[0])
            cursor=lookup_offset
            while (item:=struct.unpack_from('<Q',data,cursor)[0]):
                if item>>63:symbols.append(item&0xffff)
                else:
                    start=pe_offset(data,item)+2;symbols.append(data[start:data.index(0,start)])
                cursor+=8
        descriptor+=20
    assert dlls=={b'kernel32.dll',b'oleaut32.dll'},(filename,dlls)
    assert len(symbols)==7 and set(symbols)==({2,4,6,7,8,9,10} if ordinal else {b'SysAllocString',b'SysAllocStringLen',b'SysFreeString',b'SysStringLen',b'VariantInit',b'VariantClear',b'VariantCopy'}),(filename,symbols)
    for mode in windows_modes:run([*mode,program],stdout=automation_output)
    with tempfile.TemporaryDirectory() as tmp:
        broken=pathlib.Path(tmp)/'bad-automation.exe'
        if ordinal:
            malformed=bytearray(data);struct.pack_into('<Q',malformed,lookup_offset,0x8000000000000003)
            broken.write_bytes(malformed)
            for mode in windows_modes:run([*mode,broken],code=125,stdout=b'',stderr=b'Unsupported Windows API: OLEAUT32.dll!#3')
        else:
            broken.write_bytes(data.replace(b'OLEAUT32.dll',b'KERNEL32.dll'))
            for mode in windows_modes:run([*mode,broken],code=125,stdout=b'',stderr=b'Unsupported Windows API: KERNEL32.dll!Sys')
run(['--syscalls',ROOT/'artifacts/windows-automation.exe'],stdout=automation_output,stderr=b'oleaut32!VariantCopy')
for mode in windows_modes:
    run([*mode,windows_process,*windows_arguments],stdout=windows_output)
    with tempfile.TemporaryDirectory() as tmp:
        path=pathlib.Path(tmp)/'Windows é🚀 file.txt'
        guest=ROOT/'artifacts/windows-files.exe'
        run([*mode,guest,path],stdout=b'windows files: denied\n')
        assert not path.exists()
        run([*mode,'--allow-files',guest,path],stdout=b'windows files: ok\n')
        assert path.read_bytes()==b'Windows file\n'
        path.unlink()
        run([*mode,'--allow-files','--sysroot',tmp,guest,'/Windows é🚀 file.txt'],stdout=b'windows files: ok\n')
        assert path.read_bytes()==b'Windows file\n'
run(['--env','KEY=value',windows_process],code=125,stderr=b'WindowsEnvironmentUnsupported')
for mode in windows_modes:
    for namespace in ('relative','absolute','drive-relative','drive-absolute'):
        rooted=namespace.endswith('absolute')
        with tempfile.TemporaryDirectory() as tmp:
            root=pathlib.Path(tmp);target=root/'symlink-target.bin';target.write_bytes(b'kept outside guest link')
            (root/'link.bin').symlink_to(target)
            program=ROOT/'artifacts/windows-fileops.exe'
            options=['--sysroot',root] if rooted else []
            arguments=[namespace] if namespace!='relative' else []
            run([*mode,*options,program,*arguments],stdout=b'windows fileops: denied\n',cwd=root)
            assert sorted(p.name for p in root.iterdir())==['link.bin','symlink-target.bin']
            run([*mode,'--allow-files',*options,program,*arguments],stdout=b'windows fileops: no-overwrite moves, links, pending deletion, metadata and sparse seeks ok\n',cwd=root)
            assert target.read_bytes()==b'kept outside guest link' and not (root/'link.bin').exists()
            assert sorted(p.name for p in root.iterdir())==['moved é🚀','symlink-target.bin']
            moved=root/'moved é🚀';assert sorted(p.name for p in moved.iterdir())==['collision.bin','information.bin','renamed.bin']
            assert (moved/'collision.bin').read_bytes()==b'beta' and (moved/'renamed.bin').read_bytes()==b'alZ'+b'\0'*5
            info=(moved/'information.bin').read_bytes();assert len(info)==52
            fields=struct.unpack('<13I',info);native=(moved/'renamed.bin').stat()
            filetime=lambda ns:ns//100+116444736000000000
            assert fields[0]==0x80 and fields[8:11]==(0,8,1)
            assert fields[11]<<32|fields[12]==native.st_ino and fields[7]==(native.st_dev^(native.st_dev>>32))&0xffffffff
            assert fields[5]|fields[6]<<32==filetime(native.st_mtime_ns)
            assert fields[1]|fields[2]<<32==filetime(native.st_birthtime_ns) if hasattr(native,'st_birthtime_ns') else True
            assert native.st_mode&0o200,'Clearing read-only must restore owner write permission'
print('Windows file operations: host bytes/metadata, no-overwrite moves, links, sparse offsets and pending deletion passed')
windows_dll=ROOT/'artifacts/windows-dll.exe'
windows_root=ROOT/'artifacts/windows-sysroot'
dll_output=b'windows DLL: imports, exports, relocations and initialization ok\n'
run([windows_dll],code=125,stderr=b'MissingSysroot')
run(['--sysroot',windows_root,windows_dll],code=125,stderr=b'FileAccessDenied')
for mode in windows_modes:
    run([*mode,'--allow-files','--sysroot',windows_root,windows_dll],stdout=dll_output)
    run([*mode,'--allow-files','--sysroot',windows_root,'--max-instructions','1',windows_dll],code=125,stderr=b'InstructionLimit')
run(['inspect',windows_root/'windows-probe.dll'])
run([windows_root/'windows-probe.dll'],code=125,stderr=b'WindowsDLLExecutionUnsupported')
with tempfile.TemporaryDirectory() as tmp:
    program=pathlib.Path(tmp)/'upper.exe'
    program.write_bytes(windows_dll.read_bytes().replace(b'windows-probe.dll',b'WINDOWS-PROBE.DLL'))
    run(['--allow-files','--sysroot',windows_root,program],stdout=dll_output)
    run(['--allow-files','--sysroot',tmp,windows_dll],code=125,stderr=b'WindowsDLLNotFound')
with tempfile.TemporaryDirectory() as tmp:
    root=pathlib.Path(tmp)
    originals={name:(windows_root/name).read_bytes() for name in ['windows-helper.dll','windows-probe.dll']}
    for name,data in originals.items():(root/name).write_bytes(data)
    options=['--allow-files','--sysroot',root]
    # Replace one real named import with the export's public ordinal.
    data=bytearray(windows_dll.read_bytes())
    replaced=0
    descriptor=pe_offset(data,pe_directory(data,1)[0])
    while struct.unpack_from('<I',data,descriptor+12)[0]:
        lookup=struct.unpack_from('<I',data,descriptor)[0] or struct.unpack_from('<I',data,descriptor+16)[0]
        thunk=pe_offset(data,lookup)
        while struct.unpack_from('<Q',data,thunk)[0]:
            item=struct.unpack_from('<Q',data,thunk)[0]
            name=pe_offset(data,item)+2
            if data[name:name+6]==b'probe\0':
                struct.pack_into('<Q',data,thunk,2**63|7);replaced+=1
            thunk+=8
        descriptor+=20
    assert replaced==1,'fixture must import probe by name before ordinal mutation'
    program=root/'ordinal.exe';program.write_bytes(data)
    for mode in windows_modes:run([*mode,*options,program],stdout=dll_output)
    # Mutate actual library tables/code, keeping the executable unchanged.
    helper=originals['windows-helper.dll'];optional=struct.unpack_from('<I',helper,60)[0]+24
    export=pe_offset(helper,pe_directory(helper,0)[0])
    entry=pe_offset(helper,struct.unpack_from('<I',helper,optional+16)[0])
    mutations=[(optional+116+5*8,'I',0,b'PERelocationsMissing'),
               (optional+112+9*8,'II',(0x1000,1),b'InvalidPETLS'),
               (export+20,'I',65537,b'InvalidWindowsExport'),
               (export+28,'I',2**32-1,b'InvalidWindowsRva'),
               (pe_offset(helper,struct.unpack_from('<I',helper,export+36)[0]),'H',65535,b'InvalidWindowsExport')]
    for offset,fmt,value,error in mutations:
        data=bytearray(helper);struct.pack_into('<'+fmt,data,offset,*(value if isinstance(value,tuple) else (value,)))
        (root/'windows-helper.dll').write_bytes(data)
        for mode in windows_modes:run([*mode,*options,windows_dll],code=125,stdout=b'',stderr=error)
    data=bytearray(helper);data[entry:entry+3]=b'\x31\xc0\xc3'
    (root/'windows-helper.dll').write_bytes(data)
    for mode in windows_modes:
        failure=run([*mode,*options,windows_dll],code=125,stdout=b'',stderr=b'WindowsDLLInitializationFailed')
        assert b'Windows DLL initialization failed: windows-helper.dll' in failure.stderr
    (root/'windows-helper.dll').write_bytes(helper)
    data=bytearray(originals['windows-probe.dll'])
    forward=data.index(b'windows-helper.helper_add\0')
    data[forward:forward+26]=b'windows-probe.#10\0'.ljust(26,b'\0')
    (root/'windows-probe.dll').write_bytes(data)
    for mode in windows_modes:run([*mode,*options,windows_dll],code=125,stdout=b'',stderr=b'WindowsForwarderCycle')
print('Guest DLL rebasing, ordinal imports, initialization and malformed exports passed')
windows_dynamic=ROOT/'artifacts/windows-dynamic.exe'
dynamic_output=b'windows dynamic DLL: references, forwarders, detach and reload ok\n'
for mode in windows_modes:
    result=run([*mode,'--allow-files','--sysroot',windows_root,windows_dynamic],stdout=dynamic_output)
    assert not result.stderr
    run([*mode,windows_dynamic],code=126,stdout=b'')
    run([*mode,'--sysroot',windows_root,windows_dynamic],code=5,stdout=b'')
    run([*mode,'--allow-files','--sysroot',windows_root,'--max-instructions','1',windows_dynamic],code=125,stdout=b'',stderr=b'InstructionLimit')
if os.geteuid()!=0:
    with tempfile.TemporaryDirectory() as tmp:
        root=pathlib.Path(tmp);root.chmod(0)
        try:
            for mode in windows_modes:run([*mode,'--allow-files','--sysroot',root,windows_dynamic],code=5,stdout=b'')
        finally:root.chmod(0o700)
with tempfile.TemporaryDirectory() as tmp:
    root=pathlib.Path(tmp)
    originals={name:(windows_root/name).read_bytes() for name in ['windows-helper.dll','windows-probe.dll','windows-late.dll']}
    for name,data in originals.items():(root/name).write_bytes(data)
    options=['--allow-files','--sysroot',root]
    data=bytearray(originals['windows-probe.dll'])
    optional=struct.unpack_from('<I',data,60)[0]+24
    entry=pe_offset(data,struct.unpack_from('<I',data,optional+16)[0])
    data[entry:entry+3]=b'\x31\xc0\xc3'
    (root/'windows-probe.dll').write_bytes(data)
    for mode in windows_modes:
        result=run([*mode,*options,windows_dynamic,'rollback'],stdout=b'windows dynamic DLL: rollback ok\n')
        assert not result.stderr
    trace=run(['--syscalls',*options,windows_dynamic,'rollback'],stdout=b'windows dynamic DLL: rollback ok\n')
    assert trace.stderr.count(b'kernel32!LoadLibraryA = 0x0\n')==1
    assert trace.stderr.index(b'DLL_PROCESS_DETACH: windows-probe.dll') < trace.stderr.index(b'kernel32!LoadLibraryA = 0x0\n')
    (root/'windows-probe.dll').write_bytes(originals['windows-probe.dll'])
    (root/'windows-late.dll').unlink()
    for mode in windows_modes:run([*mode,*options,windows_dynamic,'forward-fail'],code=126,stdout=b'')
    late=originals['windows-late.dll'];optional=struct.unpack_from('<I',late,60)[0]+24
    entry=pe_offset(late,struct.unpack_from('<I',late,optional+16)[0])
    rejected=bytearray(late);rejected[entry:entry+3]=b'\x31\xc0\xc3'
    tls=bytearray(late);struct.pack_into('<II',tls,optional+112+9*8,0x1000,1)
    for data,code in [(b'MZ',193),(rejected,1114 & 255),(tls,193)]:
        (root/'windows-late.dll').write_bytes(data)
        for mode in windows_modes:run([*mode,*options,windows_dynamic,'forward-fail'],code=code,stdout=b'')
    (root/'windows-late.dll').unlink()
    os.mkfifo(root/'windows-late.dll')
    for mode in windows_modes:run([*mode,*options,windows_dynamic,'forward-fail'],code=193,stdout=b'')
    (root/'windows-late.dll').unlink()
    if os.geteuid()!=0:
        denied=root/'windows-late.dll';denied.write_bytes(late);denied.chmod(0)
        try:
            for mode in windows_modes:run([*mode,*options,windows_dynamic,'forward-fail'],code=5,stdout=b'')
        finally:denied.chmod(0o600)
print('Runtime DLL references, forwarders, detach, reload, permission failures and rollback passed')

windows_tls=ROOT/'artifacts/windows-tls.exe'
with tempfile.TemporaryDirectory() as tmp:
    root=pathlib.Path(tmp)
    for name in ['windows-helper.dll','windows-probe.dll','windows-late.dll','windows-cycle-a.dll','windows-cycle-b.dll','宇宙🚀.dll','bare']:
        (root/name).write_bytes((windows_root/name).read_bytes())
    data=bytearray((root/'windows-probe.dll').read_bytes())
    forwarder=b'OLEAUT32.SysAllocStringLen\0';offset=data.index(forwarder)
    data[offset:offset+len(forwarder)]=b'OLEAUT32.#4\0'.ljust(len(forwarder),b'\0')
    (root/'windows-probe.dll').write_bytes(data)
    for mode in windows_modes:run([*mode,'--allow-files','--sysroot',root,windows_dynamic],stdout=dynamic_output)
windows_tls_dynamic=ROOT/'artifacts/windows-tls-dynamic.exe'
tls_output=b'windows TLS: executable, DLL and callbacks ok\n'
tls_dynamic_output=b'windows dynamic TLS: callbacks, unload and fresh template ok\n'
tls_api_output=b'windows dynamic TLS: allocation, values, reuse and errors ok\n'
for mode in windows_modes:
    run([*mode,'--allow-files','--sysroot',windows_root,windows_tls],stdout=tls_output)
    run([*mode,'--allow-files','--sysroot',windows_root,windows_tls_dynamic],stdout=tls_dynamic_output)
    run([*mode,ROOT/'artifacts/windows-dynamic-tls.exe'],stdout=tls_api_output)
trace=run(['--syscalls','--allow-files','--sysroot',windows_root,windows_tls],stdout=tls_output)
assert trace.stderr.index(b'TLS_PROCESS_ATTACH: windows-tls.dll') < trace.stderr.index(b'DLL_PROCESS_ATTACH: windows-tls.dll')
with tempfile.TemporaryDirectory() as tmp:
    root=pathlib.Path(tmp)
    original=(windows_root/'windows-tls.dll').read_bytes()
    tls_rva,tls_size=pe_directory(original,9)
    assert tls_size==40
    directory=pe_offset(original,tls_rva)
    for field in (0,16,24,36):
        malformed=bytearray(original)
        if field==0:struct.pack_into('<Q',malformed,directory+field,struct.unpack_from('<Q',original,directory+field)[0]+1)
        elif field==16:struct.pack_into('<Q',malformed,directory+field,0)
        elif field==24:struct.pack_into('<Q',malformed,directory+field,0x800000000000)
        else:struct.pack_into('<I',malformed,directory+field,0x80000000)
        (root/'windows-tls.dll').write_bytes(malformed)
        for mode in windows_modes:
            run([*mode,'--allow-files','--sysroot',root,windows_tls],code=125,stderr=b'InvalidPETLS')
            run([*mode,'--allow-files','--sysroot',root,windows_tls_dynamic],code=193,stdout=b'')
print('Windows static TLS templates/callbacks, dynamic TLS APIs and malformed TLS passed')

run([ROOT/'artifacts/windows-unsupported.exe'],code=125,stderr=b'Unsupported Windows API: KERNEL32.dll!GetComputerNameA')
if platform.machine() in ['arm64','aarch64']:
    for arch in ['x86_64','riscv64','aarch64','riscv64/compressed']:
        guests=ROOT/'artifacts/guests'/arch
        for name in ['hello','compute','system']:
            interpreted=run([guests/name]);compiled=run(['--jit',guests/name]);assert (interpreted.stdout,interpreted.stderr)==(compiled.stdout,compiled.stderr)
        run(['--jit','--max-instructions','1',guests/'compute'],code=125,stderr=b'InstructionLimit')
        if arch=='riscv64/compressed':
            run(['--jit',guests/'hello-pie'],stdout=b'Hello from foreign Linux machine code!\n')
            run(['--jit','--env','KEY=value',guests/'arguments','foo','bar'],stdout=b'argc=3\nfoo\nbar\nKEY=value\n')
            run(['--jit',guests/'echo'],code=37,stdout=b'input from host\n',stderr=b'guest stderr\n',input=b'input from host\n')
            with tempfile.TemporaryDirectory() as tmp:
                path=pathlib.Path(tmp)/'guest.txt'
                run(['--jit','--allow-files',guests/'files',path],stdout=b'guest file\n')
                assert path.read_bytes()==b'guest file\n'
                (path.parent/'a').touch()
                listing=run(['--jit','--allow-files',guests/'directory',path.parent])
                assert set(listing.stdout.splitlines())=={b'.',b'..',b'guest.txt',b'a'}
    run(['--jit',ROOT/'artifacts/hello.exe'],stdout=b'Hello from Windows x86-64!\n')
else:
    run(['--jit',ROOT/'artifacts/guests/x86_64/hello'],code=125,stderr=b'UnsupportedJitHost')
print('Debugger, PE32+ Windows and JIT differential checks passed')

run([ROOT/'artifacts/musl-hello'],stdout=b'Hello from static musl!\n')
if platform.machine() in ['arm64','aarch64']:run(['--jit',ROOT/'artifacts/musl-hello'],stdout=b'Hello from static musl!\n')
print('Static x86-64 musl Hello World passed')

expected=b'ba690c62ba5fb61d\n'
for arch in ['x86_64','riscv64','aarch64','riscv64/compressed']:
    run([ROOT/'artifacts/guests'/arch/'benchmark'],stdout=expected)
    if platform.machine() in ['arm64','aarch64']:run(['--jit',ROOT/'artifacts/guests'/arch/'benchmark'],stdout=expected)
with tempfile.TemporaryDirectory() as tmp:
    file=pathlib.Path(tmp)/'macho'
    header=struct.pack('<IiiIIIII',0xfeedfacf,0x100000c,0,2,2,96,0,0)
    segment=struct.pack('<II16sQQQQiiII',0x19,72,b'__TEXT',0x100000000,4096,0,132,5,5,0,0)
    main=struct.pack('<IIQQ',0x80000028,24,128,0)
    file.write_bytes(header+segment+main+b'\x1f\x20\x03\xd5')
    run(['inspect',file]);run([file],code=125,stderr=b'UnsupportedInstruction')
    data=bytearray(file.read_bytes());struct.pack_into('<I',data,16,4097);file.write_bytes(data);run(['inspect',file],code=125,stderr=b'InvalidMachOCommands')
print('Benchmarks and Mach-O inspection passed')

if platform.system()=='Darwin':
    for arch in ['x86_64','aarch64']:
        guests=ROOT/'artifacts/macos'/arch
        modes=[[]]+([['--jit']] if platform.machine() in ['arm64','aarch64'] else [])
        for mode in modes:
            run([*mode,guests/'hello'],stdout=b'Hello from macOS guest machine code!\n')
            run([*mode,guests/'system'],stdout=b'macOS system: ok\n')
            run([*mode,guests/'echo'],code=37,stdout=b'Darwin input\n',stderr=b'Darwin guest stderr\n',input=b'Darwin input\n')
            run([*mode,'--env','KEY=value',guests/'arguments','foo','é🚀'],stdout='foo\né🚀\nKEY=value\n'.encode())
            run([*mode,guests/'arguments'],stdout=b'')
            run([*mode,'--max-instructions','1',guests/'hello'],code=125,stdout=b'',stderr=b'InstructionLimit')
            run([*mode,guests/'system','protect'],code=125,stdout=b'',stderr=b'PermissionDenied')
            with tempfile.TemporaryDirectory() as tmp:
                path=pathlib.Path(tmp)/'Darwin é🚀 file.txt'
                run([*mode,guests/'files',path],stdout=b'macOS files: denied\n')
                assert not path.exists()
                run([*mode,'--allow-files',guests/'files',path],stdout=b'macOS files: ok\n')
                assert path.read_bytes()==b'Darwin file\n'
                path.unlink()
                run([*mode,'--allow-files','--sysroot',tmp,guests/'files','/Darwin é🚀 file.txt'],stdout=b'macOS files: ok\n')
                assert path.read_bytes()==b'Darwin file\n'
                path.unlink()
                run([*mode,'--allow-files',guests/'files',path,'eof'],code=125,stdout=b'',stderr=b'BusError')
                assert path.read_bytes()==b'Darwin file\n'
        run(['trace',guests/'hello'],stdout=b'Hello from macOS guest machine code!\n',stderr=b'Darwin syscall write')
        run(['debug',guests/'hello'],input=b'syscalls\nrun\nquit\n',stderr=b'Darwin syscall write')
        run(['inspect','--ir','--count','3',guests/'hello'])
        run(['inspect',guests/'hello'],stdout=None,stderr=None)
        if {'arm64':'aarch64','x86_64':'x86_64'}.get(platform.machine())==arch:
            # Same syscall source, compiled with ordinary native startup. This does
            # not claim the host accepts the standalone LC_UNIXTHREAD executable.
            for name,stdin in [('hello',None),('system',None),('echo',b'Darwin input\n')]:
                native=subprocess.run([guests/(name+'-native')],input=stdin,capture_output=True,env={},timeout=20)
                interpreted=run([guests/name],code=37 if name=='echo' else 0,input=stdin)
                assert (native.returncode,native.stdout,native.stderr)==(interpreted.returncode,interpreted.stdout,interpreted.stderr)
            with tempfile.TemporaryDirectory() as tmp:
                native_path=pathlib.Path(tmp)/'native.txt';guest_path=pathlib.Path(tmp)/'guest.txt'
                native=subprocess.run([guests/'files-native',native_path],capture_output=True,env={},timeout=20)
                interpreted=run(['--allow-files',guests/'files',guest_path])
                assert (native.returncode,native.stdout,native.stderr)==(interpreted.returncode,interpreted.stdout,interpreted.stderr)
                assert native_path.read_bytes()==guest_path.read_bytes()==b'Darwin file\n'
            run([guests/'hello-native'],code=125,stdout=b'',stderr=b'MachOLibrariesUnsupported')
            print(arch,': native-source Darwin syscall comparisons passed')
        with tempfile.TemporaryDirectory() as tmp:
            program=pathlib.Path(tmp)/'malformed-macho'
            original=(guests/'hello').read_bytes()
            commands=[];off=32
            for n in range(struct.unpack_from('<I',original,16)[0]):
                kind,size=struct.unpack_from('<II',original,off);commands.append((kind,off,size));off+=size
            text=next(off for kind,off,size in commands if kind==0x19 and original[off+8:off+14]==b'__TEXT')
            thread=next(off for kind,off,size in commands if kind==5)
            pc=struct.unpack_from('<Q',original,thread+16+(16 if arch=='x86_64' else 32)*8)[0]
            address,fileoff=struct.unpack_from('<Q',original,text+24)[0],struct.unpack_from('<Q',original,text+40)[0]
            entry=fileoff+pc-address
            mutations=[(text+24,'Q',0xffffffffffffffff,b'AddressOverflow'),
                       (text+32,'Q',512*1024*1024,b'InvalidMachOMapping'),
                       (text+60,'I',7,b'InvalidMachOProtection'),
                       (text+64,'I',65535,b'InvalidMachOSegment'),
                       (text+72+40,'Q',0xffffffffffffffff,b'InvalidMachOSection'),
                       (text+72+60,'I',1,b'MachORelocationsUnsupported'),
                       (thread+12,'I',1,b'UnsupportedMachOThreadState'),
                       (thread+16+(16 if arch=='x86_64' else 32)*8,'Q',0,b'InvalidMachOEntry'),
                       (12,'I',6,b'MachOExecutableRequired')]
            for offset,fmt,value,error in mutations:
                data=bytearray(original);struct.pack_into('<'+fmt,data,offset,value);program.write_bytes(data)
                run([program],code=125,stdout=b'',stderr=error)
            # Replace actual entry instructions to exercise unsupported traps/classes.
            code=b'\xb8\xff\xff\x00\x02\x0f\x05' if arch=='x86_64' else struct.pack('<II',0xd29ffff0,0xd4001001)
            data=bytearray(original);data[entry:entry+len(code)]=code;program.write_bytes(data)
            for mode in modes:run([*mode,program],code=125,stdout=b'',stderr=b'UnsupportedMacOSSyscall')
            code=b'\xb8\x04\x00\x00\x01\x0f\x05' if arch=='x86_64' else struct.pack('<II',0x92800010,0xd4001001)
            data=bytearray(original);data[entry:entry+len(code)]=code;program.write_bytes(data)
            run([program],code=125,stdout=b'',stderr=b'UnsupportedMacOSSyscallClass')
            if arch=='aarch64':
                data=bytearray(original);struct.pack_into('<I',data,entry,0xd4000001);program.write_bytes(data)
                run([program],code=125,stdout=b'',stderr=b'UnsupportedSyscallTrap')
    print('Mach-O x86-64/AArch64 guest code, Darwin ABI, files and JIT comparisons passed')

with tempfile.TemporaryDirectory() as tmp:
    file=pathlib.Path(tmp)/'pe'
    original=(ROOT/'artifacts/hello.exe').read_bytes();pe=struct.unpack_from('<I',original,60)[0]
    for off,fmt,value in [(60,'I',2**32-1),(pe+6,'H',65535),(pe+24+56,'I',2**32-1),(pe+24+108,'I',65535)]:
        data=bytearray(original);struct.pack_into('<'+fmt,data,off,value);file.write_bytes(data);run(['inspect',file],code=125)
    # Import table entries are guest RVAs, never unchecked host-sized offsets.
    optional=pe+24
    imports=struct.unpack_from('<I',original,optional+112+8)[0]
    descriptor=pe_offset(original,imports);lookup=struct.unpack_from('<I',original,descriptor)[0]
    if not lookup:lookup=struct.unpack_from('<I',original,descriptor+16)[0]
    data=bytearray(original);struct.pack_into('<Q',data,pe_offset(original,lookup),2**63-1)
    file.write_bytes(data);run([file],code=125,stderr=b'InvalidWindowsImport')
print('Malformed PE and import checks passed')
