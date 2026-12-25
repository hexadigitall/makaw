"""Create a small, deterministic, searchable PDF for the packaged Reader proof."""

import argparse
from pathlib import Path


def make_pdf(title: str, page_two: str) -> bytes:
    def escape(text: str) -> bytes:
        return text.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)").encode("ascii")

    def content(lines: list[str]) -> bytes:
        stream = b"BT\n/F1 22 Tf\n60 715 Td\n(" + escape(lines[0]) + b") Tj\n"
        for line in lines[1:]:
            stream += b"/F1 14 Tf\n0 -35 Td\n(" + escape(line) + b") Tj\n"
        stream += b"ET\n"
        return b"<< /Length " + str(len(stream)).encode() + b" >>\nstream\n" + stream + b"endstream"

    objects = [
        b"<< /Type /Catalog /Pages 2 0 R >>",
        b"<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>",
        b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 5 0 R >> >> /Contents 6 0 R >>",
        b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 5 0 R >> >> /Contents 7 0 R >>",
        b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
        content([title, "Overview", "A disposable document for Makaw Desktop QA.", "The search phrase is on the next page."]),
        content([title, "Results", page_two, "Bookmark this page and continue here after reopening."]),
    ]
    pdf = bytearray(b"%PDF-1.4\n%\xe2\xe3\xcf\xd3\n")
    offsets = [0]
    for number, obj in enumerate(objects, 1):
        offsets.append(len(pdf))
        pdf += f"{number} 0 obj\n".encode() + obj + b"\nendobj\n"
    xref = len(pdf)
    pdf += f"xref\n0 {len(offsets)}\n0000000000 65535 f \n".encode()
    for offset in offsets[1:]:
        pdf += f"{offset:010} 00000 n \n".encode()
    pdf += f"trailer\n<< /Size {len(offsets)} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode()
    return bytes(pdf)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("path", type=Path)
    parser.add_argument("--title", default="Harbour report")
    parser.add_argument("--phrase", default="Harbour marker ultraviolet")
    args = parser.parse_args()
    with args.path.open("xb") as output:
        output.write(make_pdf(args.title, args.phrase))
