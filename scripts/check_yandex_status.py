"""Exercise the Yandex `account/status` parsing with real response shapes."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
source = root / "Cadence/Sources/YandexAccountStatus.swift"

fixture = r'''
import Foundation

func result(_ json: String) -> [String: Any] {
    let data = Data(json.utf8)
    guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let result = root["result"] as? [String: Any] else {
        fatalError("fixture is not JSON")
    }
    return result
}

// The live shape: `plus` sits beside `account`, `hasPlus` inside it.
let subscriber = result("""
{"result":{"account":{"uid":42,"login":"tema","displayName":"тёма"},
"plus":{"hasPlus":true,"isTutorialCompleted":true},
"permissions":{"values":[]}}}
""")
precondition(YandexAccountStatus.hasPlus(in: subscriber))
precondition(YandexAccountStatus.displayName(in: subscriber) == "тёма")

// The shape that used to be read: a boolean inside the account.
let subscriberLegacy = result("""
{"result":{"account":{"login":"tema","plus":true}}}
""")
precondition(YandexAccountStatus.hasPlus(in: subscriberLegacy))
precondition(YandexAccountStatus.displayName(in: subscriberLegacy) == "tema")

// No subscription at all.
let free = result("""
{"result":{"account":{"displayName":"тёма"},"plus":{"hasPlus":false}}}
""")
precondition(!YandexAccountStatus.hasPlus(in: free))

// An empty answer is not a subscription.
let empty = result(#"{"result":{"account":{}}}"#)
precondition(!YandexAccountStatus.hasPlus(in: empty))
precondition(YandexAccountStatus.displayName(in: empty) == nil)

// Padding around a display name is not part of the name.
let padded = result("""
{"result":{"account":{"displayName":"  тёма  "},"plus":{"hasPlus":true}}}
""")
precondition(YandexAccountStatus.displayName(in: padded) == "тёма")

print("PASS: Yandex Plus is read from result.plus.hasPlus, legacy flags, names and empties")
'''

with tempfile.TemporaryDirectory() as directory:
    main = Path(directory) / "main.swift"
    main.write_text(fixture)
    binary = Path(directory) / "check"
    subprocess.run(
        ["swiftc", "-O", str(source), str(main), "-o", str(binary)],
        check=True,
    )
    subprocess.run([str(binary)], check=True)
