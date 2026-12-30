#!/usr/bin/env python3
"""Loads a program into the SoC over the USB cable of the Zybo and shows its console.

    zsoc.py [PROGRAM.bin] [--seconds N]

Without a program it only opens the console. Keys go to the program, Ctrl+] ends it.
Needs OpenOCD, in the PATH or in ~/oss-cad-suite; protocol: rtl/soc/jtag_bridge.sv
"""
import argparse, os, re, select, shutil, socket, subprocess, sys, tempfile, termios, time, tty

RAM, RAM_SIZE = 0x80000000, 128 * 1024
HERE = os.path.dirname(os.path.abspath(__file__))
NOP, ADDRESS, WRITE, HOLD, CHAR, READ = range(6)


class Link:
    def __init__(self):
        with socket.socket() as s:                     # a free port, so other OpenOCDs do not matter
            s.bind(("127.0.0.1", 0))
            port = s.getsockname()[1]
        self.log = tempfile.TemporaryFile("w+")
        self.proc = subprocess.Popen(
            [shutil.which("openocd") or os.path.expanduser("~/oss-cad-suite/bin/openocd"), "-c", "bindto 127.0.0.1", "-c", f"tcl_port {port}", "-c", "telnet_port disabled",
             "-c", "gdb_port disabled", "-f", f"{HERE}/openocd.cfg", "-c", "init", "-c", "irscan zynq_pl.bs 0x02"],
            stdin=subprocess.DEVNULL, stdout=self.log, stderr=self.log)
        for _ in range(100):
            try:
                self.sock = socket.create_connection(("127.0.0.1", port))
                self.sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                break
            except OSError:
                if self.proc.poll() is not None:
                    break
                time.sleep(0.05)
        else:
            self.proc.kill()
        if self.proc.poll() is not None:
            self.log.seek(0)
            sys.exit("OpenOCD did not start. Is the board on and connected?\n" + self.log.read())
        self.check(self.scan(NOP))

    def tcl(self, command):
        self.sock.sendall(command.encode() + b"\x1a")
        answer = b""
        while not answer.endswith(b"\x1a"):
            part = self.sock.recv(65536)
            if not part:
                sys.exit("OpenOCD ended")
            answer += part
        return answer[:-1].decode()

    def scan(self, op, data=0):
        low, high = self.tcl(f"scan {op} {data:#x}").split()
        return int(high, 16) << 32 | int(low, 16)

    @staticmethod
    def check(answer):
        if answer >> 32 not in (0xA, 0xB):
            sys.exit(f"No answer from the SoC ({answer:09x}). Load the bitstream first: make program")

    def svf(self, lines):
        with tempfile.NamedTemporaryFile("w", suffix=".svf") as f:
            f.write("ENDDR IDLE;\nENDIR IDLE;\nSIR 6 TDI (02);\n" + "\n".join(lines) + "\n")
            f.flush()
            answer = self.tcl(f"if {{[catch {{svf -quiet -tap zynq_pl.bs {f.name}}}]}} {{return BAD}} {{return ok}}")
        self.tcl("irscan zynq_pl.bs 0x02")             # OpenOCD forgets the register that svf selected
        return "BAD" not in answer

    def load(self, image):
        if len(image) > RAM_SIZE:
            sys.exit(f"{len(image)} bytes do not fit into {RAM_SIZE}")
        image += bytes(-len(image) % 4)
        words = [int.from_bytes(image[i:i + 4], "little") for i in range(0, len(image), 4)]
        sdr = lambda op, data: f"SDR 36 TDI ({op:x}{data:08x})"
        start = time.time()
        ok = self.svf([sdr(HOLD, 1) + ";", sdr(ADDRESS, RAM) + ";"] + [sdr(WRITE, w) + ";" for w in words])
        ok = ok and self.svf([sdr(ADDRESS, RAM) + ";", sdr(READ, 0) + ";"] +
                             [sdr(READ, 0) + f" TDO (b{w:08x}) MASK (fffffffff);" for w in words])
        if not ok:
            self.log.seek(0)
            sys.exit("The program was not stored correctly:\n" + self.log.read()[-1500:])
        self.scan(HOLD, 0)
        print(f"{len(image)} bytes loaded and read back in {time.time() - start:.1f} s", flush=True)

    def read(self):
        chars = bytearray()
        for a in self.tcl("poll 64").split():
            value = int(a, 16)
            self.check(value)
            if value & 0x100:
                chars.append(value & 0xFF)
        return bytes(chars)

    def close(self):
        try:
            self.tcl("shutdown")
        except (OSError, SystemExit):
            pass
        self.proc.wait(5)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("program", nargs="?")
    p.add_argument("--seconds", type=float, help="end after this time")
    args = p.parse_args()
    link = Link()
    keys = sys.stdin.isatty()
    old = termios.tcgetattr(sys.stdin) if keys else None
    try:
        if args.program:
            with open(args.program, "rb") as f:
                link.load(f.read())
        end = time.time() + args.seconds if args.seconds else None
        if keys:
            print("Ctrl+] ends the console", flush=True)
            tty.setraw(sys.stdin)
        while end is None or time.time() < end:
            text = link.read()
            if text:
                sys.stdout.buffer.write(re.sub(rb"(?<!\r)\n", b"\r\n", text) if keys else text.replace(b"\r", b""))
                sys.stdout.flush()
            if keys and select.select([sys.stdin], [], [], 0 if text else 0.01)[0]:
                for c in os.read(sys.stdin.fileno(), 16):
                    if c == 0x1D:
                        return
                    a = link.scan(CHAR, c)
                    if a >> 32 == 0xA and a & 0x100:
                        sys.stdout.buffer.write(bytes([a & 0xFF]))
            elif not text:
                time.sleep(0.02)
    except KeyboardInterrupt:
        pass
    finally:
        if keys:
            termios.tcsetattr(sys.stdin, termios.TCSADRAIN, old)
            print()
        link.close()


if __name__ == "__main__":
    main()
