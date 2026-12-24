#!/usr/bin/env python3
"""A pretend UniFi access point, to test that this server really manages a device.

usage: fake-ap.py STATE_FILE INFORM_URL [ROUNDS]

It speaks the inform protocol that UniFi devices use on port 8080. It keeps its device
key in STATE_FILE, like a real one keeps it in flash, and starts with the factory key
that every unadopted device has. Each round sends one inform and prints the answer:

    inform: HTTP 404 (device not known) | factory key    the server has seen it, nothing more
    inform: answer setparam | adopted key                the server adopted it and sent a key
    inform: answer noop | adopted key                    the server knows it and its key

An answer that decrypts with the device's own key proves the server still knows the
device. That is what tests/integration.sh looks for after a restart and after a restore.

It is not a real device: no radios, no clients, no firmware update, and no setting is
applied. It proves the adoption path and nothing about real hardware.
Needs the Python "cryptography" package (Debian and Ubuntu: python3-cryptography).
"""
import json, os, re, struct, sys, time, urllib.error, urllib.request, zlib
from cryptography.hazmat.backends import default_backend
from cryptography.hazmat.primitives import padding
from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

FACTORY_KEY = "ba86f2bbe107c7c57eb5f2690775c712"  # public default key of every unadopted device
MAC = "02:15:6d:00:00:42"
state_file, url = sys.argv[1], sys.argv[2]
rounds = int(sys.argv[3]) if len(sys.argv) > 3 else 1
state = {"key": FACTORY_KEY, "cfgversion": "?", "gcm": False, "started": time.time()}
if os.path.exists(state_file):
    state.update(json.load(open(state_file)))


def seal(body):
    iv, flags = os.urandom(16), 1 | (8 if state["gcm"] else 0)
    key = bytes.fromhex(state["key"])
    head = lambda n: b"TNBU" + struct.pack(">I", 0) + bytes.fromhex(MAC.replace(":", "")) + struct.pack(">H", flags) + iv + struct.pack(">II", 1, n)
    if state["gcm"]:
        h = head(len(body) + 16)
        return h + AESGCM(key).encrypt(iv, body, h)
    pad = padding.PKCS7(128).padder()
    enc = Cipher(algorithms.AES(key), modes.CBC(iv), default_backend()).encryptor()
    data = enc.update(pad.update(body) + pad.finalize()) + enc.finalize()
    return head(len(data)) + data


def unseal(p):
    flags, iv, (_, n) = struct.unpack(">H", p[14:16])[0], p[16:32], struct.unpack(">II", p[32:40])
    key, data = bytes.fromhex(state["key"]), p[40:40 + n]
    if flags & 8:
        data = AESGCM(key).decrypt(iv, data, p[:40])
    elif flags & 1:
        dec = Cipher(algorithms.AES(key), modes.CBC(iv), default_backend()).decryptor()
        un = padding.PKCS7(128).unpadder()
        data = un.update(dec.update(data) + dec.finalize()) + un.finalize()
    if flags & 2:
        data = zlib.decompress(data)
    return json.loads(data)


def inform():
    adopted = state["key"] != FACTORY_KEY
    ip = re.search(r"//([^:/]+)", url).group(1)
    body = {
        "mac": MAC, "serial": MAC.replace(":", "").upper(), "ip": "192.0.2.42", "netmask": "255.255.255.0",
        "model": "U7LT", "model_display": "UAP-AC-Lite", "version": "6.6.77.15402", "hostname": "fake-ap",
        "default": not adopted, "state": 2 if adopted else 1, "cfgversion": state["cfgversion"],
        "inform_url": url, "inform_ip": ip, "uptime": int(time.time() - state["started"]) + 60, "time": int(time.time()),
        "bootrom_version": "unifi-v1.6.7", "required_version": "3.4.1", "fw_caps": 0, "hw_caps": 0, "isolated": False, "locating": False,
        "uplink": "eth0", "sys_stats": {"loadavg_1": "0.1", "loadavg_5": "0.1", "loadavg_15": "0.1", "mem_total": 128000000, "mem_used": 64000000, "mem_buffer": 0},
        "system-stats": {"cpu": "2", "mem": "50", "uptime": "60"},
        "if_table": [{"name": "eth0", "mac": MAC, "ip": "192.0.2.42", "netmask": "255.255.255.0", "up": True, "speed": 1000, "full_duplex": True, "num_port": 1,
                      "rx_bytes": 1, "tx_bytes": 1, "rx_packets": 1, "tx_packets": 1, "rx_errors": 0, "tx_errors": 0, "rx_dropped": 0, "tx_dropped": 0, "rx_multicast": 0}],
        "radio_table": [{"name": "wifi0", "radio": "ng", "builtin_antenna": True, "max_txpower": 20, "nss": 2}, {"name": "wifi1", "radio": "na", "builtin_antenna": True, "max_txpower": 20, "nss": 2}],
        "vap_table": [], "ethernet_table": [{"mac": MAC, "name": "eth0", "num_port": 1}],
    }
    req = urllib.request.Request(url, seal(json.dumps(body).encode()), {"Content-Type": "application/x-binary", "User-Agent": "AirControl Agent v1.0"})
    try:
        answer = unseal(urllib.request.urlopen(req, timeout=15).read())
    except urllib.error.HTTPError as e:
        return f"HTTP {e.code} (device not known)"
    except Exception as e:
        return f"no usable answer: {type(e).__name__} {e}"
    for name, value in re.findall(r"^(authkey|cfgversion|use_aes_gcm)=(.*)$", answer.get("mgmt_cfg", ""), re.M):
        if name == "authkey":
            state["key"] = value
        elif name == "cfgversion":
            state["cfgversion"] = value
        else:
            state["gcm"] = value == "true"
    state["cfgversion"] = answer.get("cfgversion", state["cfgversion"])
    return f"answer {answer.get('_type')}"


for i in range(rounds):
    if i:
        time.sleep(4)
    print("inform:", inform(), "| adopted key" if state["key"] != FACTORY_KEY else "| factory key", flush=True)
    json.dump(state, open(state_file, "w"))
