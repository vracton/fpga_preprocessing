"""Simple webcam face detector using OpenCV's Viola-Jones cascade."""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

import cv2


def resolve_cascade_path() -> Path:
	"""Return absolute path to the Haar cascade file shipped in ../models."""
	project_root = Path(__file__).resolve().parent.parent.parent
	cascade_path = project_root / "models" / "haarcascade_frontalface_alt2.xml"
	if not cascade_path.is_file():
		raise FileNotFoundError(
			f"Cannot locate Haar cascade at {cascade_path}. Ensure the file exists."
		)
	return cascade_path


def create_argument_parser() -> argparse.ArgumentParser:
	parser = argparse.ArgumentParser(
		description="Use the default webcam and Viola-Jones to draw face boxes."
	)
	parser.add_argument(
		"--camera-index",
		type=int,
		default=0,
		help="Index of the camera to open (defaults to 0).",
	)
	parser.add_argument(
		"--window-name",
		default="Viola-Jones Face Detection",
		help="Title of the preview window.",
	)
	parser.add_argument(
		"--min-size",
		type=int,
		default=20,
		help="Minimum face size in pixels to consider during detection.",
	)
	return parser


def main() -> None:
	parser = create_argument_parser()
	args = parser.parse_args()

	cascade_path = resolve_cascade_path()
	cascade = cv2.CascadeClassifier(str(cascade_path))
	if cascade.empty():
		raise RuntimeError(
			"Failed to load Haar cascade. OpenCV reported an empty classifier."
		)

	cap = cv2.VideoCapture(args.camera_index)
	if not cap.isOpened():
		raise RuntimeError(
			f"Unable to open camera index {args.camera_index}. Check device permissions."
		)

	print("Press 'q' or ESC to exit.")
	try:
		while True:
			ret, frame = cap.read()
			if not ret:
				print("Frame grab failed, stopping stream.")
				break

			gray = cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY)
			faces = cascade.detectMultiScale(
				gray,
				scaleFactor=1.1,
				minNeighbors=5,
				minSize=(args.min_size, args.min_size),
			)

			for (x, y, w, h) in faces:
				cv2.rectangle(frame, (x, y), (x + w, y + h), (0, 255, 0), 2)

			cv2.imshow(args.window_name, frame)
			key = cv2.waitKey(1) & 0xFF
			if key in (27, ord("q")):
				break
	finally:
		cap.release()
		cv2.destroyAllWindows()


if __name__ == "__main__":
	try:
		main()
	except KeyboardInterrupt:
		print("Interrupted by user, closing.")
		sys.exit(0)
