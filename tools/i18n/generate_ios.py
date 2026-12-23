#!/usr/bin/env python3
"""
GoFlows iOS çeviri üreticisi.

tools/i18n/<dil>.tsv dosyalarından (Android ile ortak anahtar seti) her dil için
GoFlows/Resources/<dil>.lproj/Localizable.strings üretir.

- Android biçim belirteçleri iOS'a çevrilir: %1$s ve %1$d -> %1$@; L() tüm argümanları metne çevirdiği için
  %d'ye metin verilirse yanlış yazılırdı. %% olduğu gibi kalır.
- Çoğul biçimler ("key#one", "key#other" ...) ayrı anahtar olarak yazılır; seçim
  Swift tarafında L10n.plural(...) içindeki dil kurallarıyla yapılır.
- tr.tsv anahtar setini tanımlar; eksik/fazla anahtar veya belirteç uyuşmazlığında hata verir.

Kullanım:  python3 tools/i18n/generate_ios.py
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TSV_DIR = os.path.join(ROOT, "tools", "i18n")
OUT_DIR = os.path.join(ROOT, "GoFlows", "Resources")

# tsv adı -> .lproj adı
LANGS = {
    "en": "en", "tr": "tr", "de": "de", "fr": "fr", "es": "es",
    "pt": "pt-BR", "it": "it", "pl": "pl", "ja": "ja", "ko": "ko",
    "zh-Hans": "zh-Hans", "zh-Hant": "zh-Hant", "nl": "nl",
}

PLACEHOLDER = re.compile(r"%(\d+)\$([sdf])")


# Info.plist izin metinleri -> tsv anahtarları
INFO_PLIST_KEYS = {
    "NSFaceIDUsageDescription": "ios_usage_faceid",
    "NSMicrophoneUsageDescription": "ios_usage_microphone",
    "NSSpeechRecognitionUsageDescription": "ios_usage_speech",
    "NSCameraUsageDescription": "ios_usage_camera",
}


def read_tsv(path):
    entries = {}
    with open(path, encoding="utf-8") as f:
        for n, line in enumerate(f, 1):
            line = line.rstrip("\n").rstrip("\r")
            if not line.strip():
                continue
            if "\t" not in line:
                sys.exit(f"{path}:{n}: TAB yok")
            key, text = line.split("\t", 1)
            entries[key] = text
    return entries


def placeholders(text):
    return sorted(set(PLACEHOLDER.findall(text)))


def to_ios(text):
    text = PLACEHOLDER.sub(lambda m: f"%{m.group(1)}$" + ("@" if m.group(2) in "sd" else m.group(2)), text)
    return text.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")


def main():
    base = read_tsv(os.path.join(TSV_DIR, "tr.tsv"))
    base_plural_roots = {k.split("#")[0] for k in base if "#" in k}
    errors = []
    for tsv, lproj in LANGS.items():
        data = read_tsv(os.path.join(TSV_DIR, f"{tsv}.tsv"))
        # Çoğul formlar dile göre farklı olabilir (ja yalnızca #other, pl #few/#many); kökler aynı olmalı.
        singles = {k for k in data if "#" not in k}
        roots = {k.split("#")[0] for k in data if "#" in k}
        base_singles = {k for k in base if "#" not in k}
        if singles != base_singles:
            errors.append(f"{tsv}: eksik {sorted(base_singles - singles)[:5]} fazla {sorted(singles - base_singles)[:5]}")
        if roots != base_plural_roots:
            errors.append(f"{tsv}: çoğul kökleri farklı {sorted(roots ^ base_plural_roots)[:5]}")
        for k, v in data.items():
            ref = base.get(k) or base.get(k.split("#")[0] + "#other")
            if ref is not None and placeholders(ref) != placeholders(v):
                # Çoğul "one" biçimi sayıyı yazmayabilir; yalnızca fazladan belirteç hatadır.
                if not ("#" in k and set(placeholders(v)) <= set(placeholders(ref))):
                    errors.append(f"{tsv}:{k}: belirteç uyuşmazlığı")
        out_dir = os.path.join(OUT_DIR, f"{lproj}.lproj")
        os.makedirs(out_dir, exist_ok=True)
        with open(os.path.join(out_dir, "Localizable.strings"), "w", encoding="utf-8") as f:
            f.write("/* tools/i18n/generate_ios.py tarafından üretildi. Elle düzenleme; tsv dosyalarını düzenle. */\n\n")
            for k in sorted(data):
                f.write(f"\"{k}\" = \"{to_ios(data[k])}\";\n")
        # İzin açıklamaları (Info.plist) da çevrilir: InfoPlist.strings.
        with open(os.path.join(out_dir, "InfoPlist.strings"), "w", encoding="utf-8") as f:
            f.write("/* tools/i18n/generate_ios.py tarafından üretildi. */\n\n")
            f.write("\"CFBundleDisplayName\" = \"Flows\";\n")
            for plist_key, key in INFO_PLIST_KEYS.items():
                f.write(f"\"{plist_key}\" = \"{to_ios(data[key])}\";\n")
    if errors:
        print("\n".join(errors))
        sys.exit(1)
    print(f"{len(LANGS)} dil yazıldı -> {OUT_DIR}")


if __name__ == "__main__":
    main()
