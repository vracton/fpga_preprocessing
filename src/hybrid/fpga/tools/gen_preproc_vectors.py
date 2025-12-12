import argparse
import json
from pathlib import Path

import cv2
import numpy as np

PAD_DEFAULT = 0

def parse_args():
    parser = argparse.ArgumentParser(
        description="Generate frame-buffer and golden output vectors for image_preprocessor testbench"
    )
    parser.add_argument("--image", type=Path, help="Path to example image (any OpenCV-supported format)")
    parser.add_argument(
        "--output-dir",
        type=Path,
        default=Path("../tb/data"),
        help="Directory where frame_mem.hex and expected_rgb.hex will be written",
    )
    parser.add_argument("--input-width", type=int, default=1080, help="Input image width expected by DUT")
    parser.add_argument("--input-height", type=int, default=1080, help="Input image height expected by DUT")
    parser.add_argument("--target-size", type=int, default=640, help="Letterbox target dimension (square)")
    parser.add_argument("--pad-value", type=int, default=PAD_DEFAULT, help="Padding value used during letterbox")
    parser.add_argument(
        "--preview",
        action="store_true",
        help="Save intermediate RGB images (input, resized, letterboxed) next to the vector files for debugging",
    )
    return parser.parse_args()


def load_or_synthesize_image(path: Path | None, width: int | None, height: int | None) -> np.ndarray:
    """Load an image or synthesize a gradient test pattern.
    
    If path is provided, loads the image and uses its native dimensions
    (width/height args are ignored). If path is None, synthesizes a gradient
    image with the specified width/height.
    """
    if path is not None:
        img = cv2.imread(str(path), cv2.IMREAD_COLOR)
        if img is None:
            raise FileNotFoundError(f"Could not read image at {path}")
        # Use the image's native dimensions - don't resize
        return img
    else:
        # Synthesize gradient image with specified dimensions
        if width is None or height is None:
            raise ValueError("width and height must be specified when synthesizing an image")
        y_grid, x_grid = np.indices((height, width))
        img = np.zeros((height, width, 3), dtype=np.uint8)
        img[..., 0] = (x_grid * 255) // max(1, width - 1)
        img[..., 1] = (y_grid * 255) // max(1, height - 1)
        img[..., 2] = ((x_grid + y_grid) * 255) // max(1, width + height - 2)
        return img


def write_frame_mem(path: Path, bgr: np.ndarray) -> None:
    height, width, _ = bgr.shape
    with path.open("w", encoding="ascii") as f:
        for y in range(height):
            for x in range(width):
                b, g, r = bgr[y, x]
                f.write(f"{b:02x}{g:02x}{r:02x}\n")


def compute_letterbox(rgb: np.ndarray, target: int, pad_value: int) -> dict:
    height, width, _ = rgb.shape
    scale_base = max(height, width)
    new_width = (width * target) // scale_base
    new_height = (height * target) // scale_base
    pad_left = (target - new_width) // 2
    pad_top = (target - new_height) // 2
    canvas = np.full((target, target, 3), pad_value, dtype=np.uint8)
    
    # Custom resize to match RTL coordinate mapping exactly
    # RTL uses: scaled = (relative * SCALE_BASE + (SCALE_NUM >> 1)) / SCALE_NUM
    # where SCALE_BASE = max(width, height), SCALE_NUM = target
    scale_num = target
    half = scale_num >> 1  # rounding offset used by RTL
    
    for out_y in range(target):
        for out_x in range(target):
            # Check if inside letterbox region
            if (out_x >= pad_left and out_x < target - (target - new_width - pad_left) and
                out_y >= pad_top and out_y < target - (target - new_height - pad_top)):
                # Map coordinates using RTL formula
                rel_x = out_x - pad_left
                rel_y = out_y - pad_top
                src_x = (rel_x * scale_base + half) // scale_num
                src_y = (rel_y * scale_base + half) // scale_num
                # Clamp to valid range
                src_x = min(src_x, width - 1)
                src_y = min(src_y, height - 1)
                canvas[out_y, out_x] = rgb[src_y, src_x]
    
    return {
        "canvas": canvas,
        "new_width": new_width,
        "new_height": new_height,
        "pad_left": pad_left,
        "pad_top": pad_top,
    }


def write_expected_rgb(path: Path, canvas: np.ndarray) -> None:
    q016 = canvas.astype(np.uint16) * 257
    with path.open("w", encoding="ascii") as f:
        for row in q016:
            for pixel in row:
                r, g, b = pixel
                f.write(f"{r:04x}{g:04x}{b:04x}\n")


def prepare_final_output(rgb: np.ndarray) -> np.ndarray:
    """Convert RGB to BGR, then to grayscale, and normalize to [0,1] range.
    
    Returns:
        Grayscale image normalized to 0-255 for PNG output
    """
    bgr = cv2.cvtColor(rgb, cv2.COLOR_RGB2BGR)
    gray = cv2.cvtColor(bgr, cv2.COLOR_BGR2GRAY)
    # Normalize to [0,1] then scale back to [0,255] for PNG
    normalized = gray.astype(np.float32) / 255.0
    return (normalized * 255).astype(np.uint8)


def maybe_save_preview(base_dir: Path, rgb_input: np.ndarray, letterbox_info: dict) -> None:
    preview_dir = base_dir / "preview"
    preview_dir.mkdir(parents=True, exist_ok=True)
    cv2.imwrite(str(preview_dir / "rgb_input.png"), cv2.cvtColor(rgb_input, cv2.COLOR_RGB2BGR))
    cv2.imwrite(
        str(preview_dir / "letterbox.png"),
        cv2.cvtColor(letterbox_info["canvas"], cv2.COLOR_RGB2BGR),
    )


def main():
    args = parse_args()
    args.output_dir.mkdir(parents=True, exist_ok=True)

    bgr = load_or_synthesize_image(args.image, args.input_width, args.input_height)
    
    # Get actual dimensions from loaded image
    actual_height, actual_width = bgr.shape[:2]
    
    write_frame_mem(args.output_dir / "frame_mem.hex", bgr)

    rgb = cv2.cvtColor(bgr, cv2.COLOR_BGR2RGB)
    letterbox = compute_letterbox(rgb, args.target_size, args.pad_value)
    write_expected_rgb(args.output_dir / "expected_rgb.hex", letterbox["canvas"])

    # Generate final output with BGR conversion and color normalization
    final_bgr = prepare_final_output(letterbox["canvas"])
    cv2.imwrite(str(args.output_dir / "final.png"), final_bgr)

    meta = {
        "input_width": actual_width,
        "input_height": actual_height,
        "target_size": args.target_size,
        "pad_value": args.pad_value,
        "new_width": letterbox["new_width"],
        "new_height": letterbox["new_height"],
        "pad_left": letterbox["pad_left"],
        "pad_top": letterbox["pad_top"],
        "source_image": str(args.image) if args.image else "synthetic_gradient",
    }
    with (args.output_dir / "metadata.json").open("w", encoding="utf-8") as f:
        json.dump(meta, f, indent=2)

    if args.preview:
        maybe_save_preview(args.output_dir, rgb, letterbox)

    print(f"Input image dimensions: {actual_width}x{actual_height}")
    print(f"Letterbox: {letterbox['new_width']}x{letterbox['new_height']} with padding L={letterbox['pad_left']} T={letterbox['pad_top']}")
    print(f"Wrote frame buffer to {(args.output_dir / 'frame_mem.hex').as_posix()}")
    print(f"Wrote expected RGB data to {(args.output_dir / 'expected_rgb.hex').as_posix()}")
    print(f"Wrote final grayscale image to {(args.output_dir / 'final.png').as_posix()}")


if __name__ == "__main__":
    main()
