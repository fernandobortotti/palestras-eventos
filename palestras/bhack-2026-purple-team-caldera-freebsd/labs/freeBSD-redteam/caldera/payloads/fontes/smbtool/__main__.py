import sys, io
from smb.SMBConnection import SMBConnection
ip, share, path = sys.argv[1], sys.argv[2], sys.argv[3]
errs = []
for ntlmv2 in (True, False):
    for dtcp in (True, False):
        c = None
        try:
            c = SMBConnection('', '', 'caldera', 'target', use_ntlm_v2=ntlmv2, is_direct_tcp=dtcp)
            port = 445 if dtcp else 139
            if c.connect(ip, port, timeout=8):
                buf = io.BytesIO(); c.retrieveFile(share, path, buf); c.close()
                sys.stdout.buffer.write(buf.getvalue()); sys.exit(0)
        except Exception as e:
            errs.append("ntlmv2=%s dtcp=%s: %r" % (ntlmv2, dtcp, e))
            try:
                if c: c.close()
            except Exception:
                pass
sys.stderr.write("SMB fail:\n" + "\n".join(errs) + "\n"); sys.exit(1)
