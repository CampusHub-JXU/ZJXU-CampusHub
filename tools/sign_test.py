import hashlib

qr_code_full = "AB4035960E1B59CC6C4AFEFD2E76C4DE7403FC5DE0B19C3FDEDE13A9C606F4A69DB97ADB104353CC7E84DA2ABC7696CAB747F464D8CB2E51EB8D3352E792F926D2ED025B9706A4FE770408207BD2170B1C310D63FA738C30,12066"
qr_code = qr_code_full.split(",")[0]  # Just the hex part
time1 = "20260409172516"
sign1 = "26afc6d9c30b1e2f1ace8f316ae34d88"

print(f"QRCode (hex only): {qr_code[:50]}...")
print(f"Time: {time1}")
print(f"Sign: {sign1}")

# Try different patterns
patterns = [
    (qr_code + "|" + time1, "QRCode|Time"),
    (time1 + "|" + qr_code, "Time|QRCode"),
    (qr_code + time1, "QRCode+Time"),
]

for data, name in patterns:
    result = hashlib.md5(data.encode()).hexdigest()
    match = "MATCH" if result == sign1 else "NO"
    print(f"{match} {name}: {result}")

# Try with secrets
print("\nTrying with secrets:")
secrets = ["", "123456", "secret", "key", "zjxu", "ecard", "jiaxing"]
for secret in secrets:
    data = qr_code + "|" + time1 + "|" + secret
    result = hashlib.md5(data.encode()).hexdigest()
    match = "MATCH" if result == sign1 else "NO"
    print(f"{match} secret='{secret}': {result}")
