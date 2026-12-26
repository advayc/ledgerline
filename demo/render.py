#!/usr/bin/env python3
"""Edit the shot list below, then render a demo from the native panel captures."""
import argparse
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

from PIL import Image, ImageDraw, ImageFont, ImageOps

WIDTH = 1600
HEIGHT = 900
FONT_DIR = Path("/System/Library/Fonts/Supplemental")
BACKGROUND = "#0c1b24"
FG = "#f5f5ee"
MUTED = "#b4c6c7"
ACCENT = "#83e0c6"
RESAMPLE = Image.Resampling.LANCZOS


def font(size, bold=False):
    return ImageFont.truetype(str(FONT_DIR / ("Arial Bold.ttf" if bold else "Arial.ttf")), size)


def run(*args):
    subprocess.run(args, check=True)


def shot_list(live, before, after):
    source = "Live Excel session" if live else "Saved workbook"
    final_beat = (
        ("05-undone", "Undo in Excel.", "Excel restored the 17.5% tax rate and the starting value per share.",
         "Ledgerline restores the original tax rate and valuation in Excel.")
        if live else
        ("04-verified", "Review the revised model.", "Ledgerline saved a separate workbook and verified the one-cell edit.",
         "Ledgerline saved a separate workbook and verified the one-cell edit.")
    )
    return [
        (5, "01-audit", source, "Make the edit.\nSee what moves.",
         "A real Almarai valuation from Aswath Damodaran’s NYU Stern model.",
         "This is Ledgerline on the Almarai valuation workbook published by NYU Stern."),
        (7, "01-audit", "Audit", "Start with the model.",
         "17 sheets. 1,231 formulas. Inspect flagged cells and trace their sources.",
         "Audit a model you already have. This workbook spans seventeen sheets and more than twelve hundred formulas."),
        (7, "03-preview", "Preview", "Change the assumption.",
         "Raise effective tax from 17.5% to 18%. Review the cell and the downstream impact.",
         "Ask Ledgerline to set the effective tax rate to eighteen percent, then review the proposed edit."),
        (8, "04-verified", "Verify", "Check the valuation.",
         f"The model’s value per share moved from {before:.2f} to {after:.2f}.",
         f"The model’s value per share moved from {before:.2f} to {after:.2f}."),
        (6, final_beat[0], "Ledgerline", final_beat[1], final_beat[2], final_beat[3]),
    ]


def put_wrapped(draw, text, x, y, limit, size, color, bold=False):
    face = font(size, bold)
    for paragraph in text.split("\n"):
        line = ""
        for word in paragraph.split():
            candidate = (line + " " + word).strip()
            if line and draw.textlength(candidate, font=face) > limit:
                draw.text((x, y), line, fill=color, font=face, anchor="lt")
                y += int(size * 1.21)
                line = word
            else:
                line = candidate
        draw.text((x, y), line, fill=color, font=face, anchor="lt")
        y += int(size * 1.21)
    return y


def place_window(canvas, source, x, y, width, height, radius=18):
    with Image.open(source) as original:
        capture = ImageOps.contain(original.convert("RGB"), (width, height), RESAMPLE)
    w, h = capture.size
    mask = Image.new("L", capture.size)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, w-1, h-1), radius, fill=255)
    x += (width - w) // 2
    y += (height - h) // 2
    draw = ImageDraw.Draw(canvas)
    draw.rounded_rectangle((x-2, y-2, x+w+2, y+h+2), radius+1, fill="#35515b")
    canvas.paste(capture, (x, y), mask)


def frame(index, shot, folder, output, live):
    _, screenshot, chapter, title, description, _ = shot
    canvas = Image.new("RGB", (WIDTH, HEIGHT), BACKGROUND)
    draw = ImageDraw.Draw(canvas)
    draw.rectangle((0, 0, WIDTH, 5), fill=ACCENT)
    draw.rounded_rectangle((87, 73, 121, 107), 8, outline=ACCENT, width=2)
    draw.line((98, 83, 98, 97, 113, 97), fill=ACCENT, width=3)
    draw.text((136, 90), "Ledgerline", fill=FG, font=font(30, True), anchor="lm")
    draw.text((88, 183), chapter.upper(), fill=ACCENT, font=font(23, True), anchor="lt")
    end = put_wrapped(draw, title, 85, 230, 726, 70, FG, True)
    put_wrapped(draw, description, 90, end+43, 675, 32, MUTED)
    excel = folder / ("excel-after.png" if index >= 3 else "excel-before.png")
    if live and excel.exists():
        place_window(canvas, excel, 88, 545, 704, 245, 9)
    draw.line((88, 815, 788, 815), fill="#35515b", width=2)
    draw.text((88, 836), "ALMARAI  /  FCFF  /  NYU STERN", fill=MUTED, font=font(19, True), anchor="lt")
    place_window(canvas, folder / (screenshot + ".png"), 830, 52, 695, 798)
    canvas.save(output, optimize=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("capture_dir", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--live", action="store_true")
    args = parser.parse_args()
    log = (args.capture_dir / "result.txt").read_text()
    if "\nPASS\n" not in log or (args.live and "Undo restored" not in log):
        raise SystemExit("The chosen validation run did not pass.")
    record = re.search(r"17\.5% → 18%\. .* (\d+\.\d+) → (\d+\.\d+)\.", log)
    if not record:
        raise SystemExit("Missing verified valuation.")
    shots = shot_list(args.live, *map(float, record.groups()))
    args.output.parent.mkdir(parents=True, exist_ok=True)
    ffmpeg = shutil.which("ffmpeg")
    if not ffmpeg:
        raise SystemExit("Install FFmpeg to render this sequence.")
    with tempfile.TemporaryDirectory(prefix="ledgerline-demo-") as tmp:
        work = Path(tmp)
        clips = []
        for i, shot in enumerate(shots):
            seconds, _, _, _, _, narration = shot
            image = work / f"{i:02d}.png"
            voice = work / f"{i:02d}.aiff"
            clip = work / f"{i:02d}.mp4"
            frame(i, shot, args.capture_dir, image, args.live)
            rate = 190 if seconds == 5 else 167
            run("say", "-v", "Samantha", "-r", str(rate), "-o", str(voice), narration)
            run(ffmpeg, "-v", "warning", "-y", "-loop", "1", "-framerate", "30",
                "-i", str(image), "-i", str(voice), "-t", str(seconds),
                "-vf", "format=yuv420p", "-af", "volume=1.35,alimiter=limit=0.8,adelay=180:all=1,apad",
                "-c:v", "libx264", "-preset", "veryfast", "-crf", "17",
                "-c:a", "aac", "-ar", "48000", "-ac", "2", str(clip))
            clips.append(f"file '{clip}'")
        cuts = work / "cuts.txt"
        cuts.write_text("\n".join(clips))
        run(ffmpeg, "-v", "warning", "-y", "-safe", "0", "-f", "concat", "-i", str(cuts),
            "-c", "copy", "-movflags", "+faststart", str(args.output))
        frame(0, shots[0], args.capture_dir, args.output.with_suffix(".png"), args.live)


if __name__ == "__main__":
    main()
