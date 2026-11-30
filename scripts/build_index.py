import json
from pathlib import Path

PACKS_DIR = Path("docs/packs")
INDEX_PATH = PACKS_DIR / "index.json"
BASE_URL = "https://itskorni.github.io/chiron/packs"


def main() -> None:
    packs = []

    for file_path in sorted(PACKS_DIR.glob("*.json")):
        if file_path.name == "index.json":
            continue

        data = json.loads(file_path.read_text(encoding="utf-8"))
        words = data.get("words", [])
        name = data.get("name") or file_path.stem

        packs.append({
            "name": name,
            "url": f"{BASE_URL}/{file_path.name}",
            "count": len(words),
        })

    packs.sort(key=lambda p: p["name"].lower())

    output = {"packs": packs}
    INDEX_PATH.write_text(
        json.dumps(output, indent=2, ensure_ascii=False) + "\n",
        encoding="utf-8",
    )


if __name__ == "__main__":
    main()
