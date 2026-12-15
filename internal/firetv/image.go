package firetv

import (
	"bytes"
	"errors"
	"image/png"
)

var errUniform = errors.New("uniform_image")

// Only observe interprets blank captures. Explicit screenshots retain the original PNG.
func checkScreenPNG(data []byte) error {
	cfg, err := png.DecodeConfig(bytes.NewReader(data))
	if err != nil || cfg.Width > 8192 || cfg.Height > 8192 || cfg.Width*cfg.Height > 8192*4320 {
		return errors.New("invalid_png")
	}
	img, err := png.Decode(bytes.NewReader(data))
	if err != nil {
		return errors.New("invalid_png")
	}
	r, g, b, a := img.At(0, 0).RGBA()
	for y := 0; y < cfg.Height; y++ {
		for x := 0; x < cfg.Width; x++ {
			rr, gg, bb, aa := img.At(x, y).RGBA()
			if rr != r || gg != g || bb != b || aa != a {
				return nil
			}
		}
	}
	return errUniform
}
