# Person-count video demo

This example plays a build-time sampled RGB332 video on the DVI output. YOLO
detections are generated on the host and the FPGA `person_count` IP counts the
person records for every displayed content frame.

Default content format:

- 160x90 RGB332 source frames
- 4 content frames per second
- 320x240 framebuffer with 16:9 letterboxing
- 640x480 DVI timing
- double-buffered frame swap at the video frame boundary

Generate the header from the repository root:

```text
python sdk/software/examples/person_count_video/prepare_dvi_video.py \
  --video D:/image/people_video.mp4 \
  --model sdk/software/examples/person_count/models/yolov8n.pt \
  --out sdk/software/examples/person_count_video/dvi_video_rgb332.h \
  --preview sdk/software/examples/person_count_video/video_preview.jpg
```

UART commands are `pause`, `play`, `left`, `right`, and `restart`.
