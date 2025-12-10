import cv2
import numpy as np
import torch
from ultralytics import YOLO
import time

model = YOLO("../../models/model.pt")

cap = cv2.VideoCapture(0)

def preprocess_image(img, size=640):
	# 1 BGR to RGB
	img = cv2.cvtColor(img, cv2.COLOR_BGR2RGB)

	# 2 resize with letterbox padding
	h, w = img.shape[:2]
	r = size / max(h, w)
	new_w, new_h = int(w * r), int(h * r)
	resized = cv2.resize(img, (new_w, new_h), interpolation=cv2.INTER_LINEAR)

	# create padded image
	canvas = np.full((size, size, 3), 114, dtype=np.uint8)
	canvas[:new_h, :new_w] = resized

	# 3 normalize to 0–1
	canvas = canvas.astype(np.float32) / 255.0

	# 4 ensure contiguous memory before channel permutation to avoid negative strides
	canvas = np.ascontiguousarray(canvas)

	# 5 convert to torch
	tensor = torch.from_numpy(canvas).permute(2, 0, 1)  # CxHxW
	tensor = tensor.unsqueeze(0)  # add batch dim -> 1x3xHxW

	return tensor

while True:
	ret, frame = cap.read()
	if not ret:
		break
	
	start_time = time.perf_counter()
	tensor = frame#preprocess_image(frame) # saves ~1 ms per frame
	end_time = time.perf_counter()
	print(f"preprocessing time: {((end_time - start_time) * 1000):.4f} ms")
	scale = 640 / max(frame.shape[0], frame.shape[1])
	
	results = model(tensor, verbose=True)
	prediction = results[0]
	boxes = prediction.boxes
	if boxes is not None and boxes.xyxy.shape[0] > 0:
		xyxy = boxes.xyxy.cpu().numpy()
		confidences = boxes.conf.cpu().numpy()
		class_ids = boxes.cls.cpu().numpy().astype(int)
		h, w = frame.shape[:2]
		names = model.names
		for (x1, y1, x2, y2), conf, cls_id in zip(xyxy, confidences, class_ids):
			coords = (np.array([x1, y1, x2, y2]) / scale).astype(int)
			x1, y1, x2, y2 = coords
			x1 = max(0, min(w - 1, x1))
			y1 = max(0, min(h - 1, y1))
			x2 = max(0, min(w - 1, x2))
			y2 = max(0, min(h - 1, y2))
			class_name = names.get(cls_id, str(cls_id)) if isinstance(names, dict) else (
				names[cls_id] if 0 <= cls_id < len(names) else str(cls_id)
			)
			label = f"{class_name} {conf:.2f}"
			cv2.rectangle(frame, (x1, y1), (x2, y2), (0, 255, 0), 2)
			cv2.putText(frame, label, (x1, max(y1 - 10, 0)), cv2.FONT_HERSHEY_SIMPLEX, 0.5, (0, 255, 0), 1, cv2.LINE_AA)
	
	cv2.imshow('Camera Feed', frame)
	
	if cv2.waitKey(1) & 0xFF == ord('q'):
		break

cap.release()
cv2.destroyAllWindows()
