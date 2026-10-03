# Unit 111~120 초상화. Unit 101~110 과 같은 구도에
# UnitDataSheet 의 Material / MaterialColor 를 입힌 1254x1254 변형입니다.
# 결과: assets/unit-portraits/source/{111-120}.png

$ErrorActionPreference = "Stop"

Add-Type -AssemblyName System.Drawing

$csharp = @'
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

public static class UnitPortraitVariant {
	public static void Render(string sourcePath, string destPath, string material, int cr, int cg, int cb, int size) {
		using (Bitmap loaded = new Bitmap(sourcePath))
		using (Bitmap src = new Bitmap(loaded.Width, loaded.Height, PixelFormat.Format32bppArgb)) {
			using (Graphics g = Graphics.FromImage(src)) {
				g.DrawImage(loaded, 0, 0, loaded.Width, loaded.Height);
			}

			int w = src.Width;
			int h = src.Height;
			BitmapData data = src.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
			int stride = data.Stride;
			byte[] pixels = new byte[stride * h];
			Marshal.Copy(data.Scan0, pixels, 0, pixels.Length);
			src.UnlockBits(data);

			float[] luma = new float[w * h];
			for (int y = 0; y < h; y++) {
				int row = y * stride;
				for (int x = 0; x < w; x++) {
					int i = row + x * 4;
					luma[y * w + x] = (0.2126f * pixels[i + 2] + 0.7152f * pixels[i + 1] + 0.0722f * pixels[i]) / 255f;
				}
			}

			float[] blur = BoxBlur(luma, w, h, 3);
			float[] shadedR = new float[w * h];
			float[] shadedG = new float[w * h];
			float[] shadedB = new float[w * h];
			float mr = cr / 255f;
			float mg = cg / 255f;
			float mb = cb / 255f;

			for (int y = 0; y < h; y++) {
				for (int x = 0; x < w; x++) {
					int p = y * w + x;
					float l = luma[p];
					float detail = (l - blur[p]) * 1.15f;
					Shade(material, l, detail, x, y, mr, mg, mb, out shadedR[p], out shadedG[p], out shadedB[p]);
				}
			}

			if (material == "Neon") {
				AddBloom(shadedR, shadedG, shadedB, w, h, 14, 0.42f, 0.72f);
			} else if (material == "Ice") {
				AddBloom(shadedR, shadedG, shadedB, w, h, 6, 0.16f, 0.78f);
			}

			using (Bitmap outBmp = new Bitmap(size, size, PixelFormat.Format32bppArgb)) {
				BitmapData outData = outBmp.LockBits(new Rectangle(0, 0, size, size), ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
				int outStride = outData.Stride;
				byte[] outPixels = new byte[outStride * size];
				for (int y = 0; y < size; y++) {
					int sy = Math.Min(h - 1, (int)((y + 0.5f) * h / size));
					for (int x = 0; x < size; x++) {
						int sx = Math.Min(w - 1, (int)((x + 0.5f) * w / size));
						int p = sy * w + sx;
						int o = y * outStride + x * 4;
						outPixels[o] = ToByte(shadedB[p]);
						outPixels[o + 1] = ToByte(shadedG[p]);
						outPixels[o + 2] = ToByte(shadedR[p]);
						outPixels[o + 3] = 255;
					}
				}
				Marshal.Copy(outPixels, 0, outData.Scan0, outPixels.Length);
				outBmp.UnlockBits(outData);
				outBmp.Save(destPath, ImageFormat.Png);
			}
		}
	}

	static float Lit(float l, float detail, float subjectLuma) {
		float value = (l + detail * 0.55f) / subjectLuma;
		if (value < 0f) return 0f;
		return value;
	}

	static void Shade(string material, float l, float detail, int x, int y, float mr, float mg, float mb, out float r, out float g, out float b) {
		float n = Hash(x, y) - 0.5f;
		float coarse = Hash(x / 4, y / 4) - 0.5f;
		float lit;
		float spec;
		switch (material) {
			case "Sand":
				lit = Lit(l, detail, 0.78f) + n * 0.08f + coarse * 0.05f;
				r = mr * lit;
				g = mg * lit;
				b = mb * lit;
				return;
			case "Stone":
				lit = Lit(l, detail, 0.52f) + n * 0.12f + coarse * 0.08f;
				r = mr * lit;
				g = mg * lit;
				b = mb * lit * 0.97f;
				return;
			case "Metal":
				lit = Lit(l, detail, 0.50f);
				spec = Smooth(0.34f, 0.72f, l);
				float hot = Smooth(0.62f, 0.92f, l) + Math.Max(0f, detail) * 1.4f;
				r = mr * lit * 0.72f + spec * 0.28f + hot * 0.55f;
				g = mg * lit * 0.72f + spec * 0.30f + hot * 0.58f;
				b = mb * lit * 0.72f + spec * 0.34f + hot * 0.62f;
				return;
			case "Ice":
				lit = Lit(l, detail, 0.68f) + n * 0.03f;
				spec = Smooth(0.40f, 0.84f, l);
				r = mr * lit + spec * 0.42f;
				g = mg * lit + spec * 0.50f;
				b = mb * lit + spec * 0.62f;
				return;
			case "Glacier":
				lit = Lit(l, detail, 0.58f) + n * 0.05f + coarse * 0.04f;
				spec = Smooth(0.46f, 0.88f, l);
				r = mr * lit + spec * 0.38f;
				g = mg * lit + spec * 0.46f;
				b = mb * lit + spec * 0.58f;
				return;
			default:
				lit = Lit(l, detail, 0.72f);
				r = mr * lit;
				g = mg * lit;
				b = mb * lit;
				return;
		}
	}

	static void AddBloom(float[] r, float[] g, float[] b, int w, int h, int radius, float amount, float threshold) {
		int n = w * h;
		float[] hr = new float[n];
		float[] hg = new float[n];
		float[] hb = new float[n];
		for (int i = 0; i < n; i++) {
			hr[i] = Math.Max(0f, r[i] - threshold);
			hg[i] = Math.Max(0f, g[i] - threshold);
			hb[i] = Math.Max(0f, b[i] - threshold);
		}
		float[] br = BoxBlur(hr, w, h, radius);
		float[] bg = BoxBlur(hg, w, h, radius);
		float[] bb = BoxBlur(hb, w, h, radius);
		for (int i = 0; i < n; i++) {
			r[i] += br[i] * amount;
			g[i] += bg[i] * amount;
			b[i] += bb[i] * amount;
		}
	}

	static float[] BoxBlur(float[] src, int w, int h, int radius) {
		float[] horiz = new float[w * h];
		float[] dst = new float[w * h];
		int window = radius * 2 + 1;
		for (int y = 0; y < h; y++) {
			int row = y * w;
			float sum = 0f;
			for (int x = -radius; x <= radius; x++) {
				int sx = ClampIndex(x, w);
				sum += src[row + sx];
			}
			for (int x = 0; x < w; x++) {
				horiz[row + x] = sum / window;
				int xOut = x - radius;
				int xIn = x + radius + 1;
				sum -= src[row + ClampIndex(xOut, w)];
				sum += src[row + ClampIndex(xIn, w)];
			}
		}
		for (int x = 0; x < w; x++) {
			float sum = 0f;
			for (int y = -radius; y <= radius; y++) {
				int sy = ClampIndex(y, h);
				sum += horiz[sy * w + x];
			}
			for (int y = 0; y < h; y++) {
				dst[y * w + x] = sum / window;
				int yOut = y - radius;
				int yIn = y + radius + 1;
				sum -= horiz[ClampIndex(yOut, h) * w + x];
				sum += horiz[ClampIndex(yIn, h) * w + x];
			}
		}
		return dst;
	}

	static int ClampIndex(int v, int size) {
		if (v < 0) return 0;
		if (v >= size) return size - 1;
		return v;
	}

	static float Pow(float v, float exp) {
		if (v < 0f) v = 0f;
		if (v > 1.5f) v = 1.5f;
		return (float)Math.Pow(v, exp);
	}

	static float Smooth(float e0, float e1, float x) {
		float t = (x - e0) / (e1 - e0);
		if (t < 0f) t = 0f;
		else if (t > 1f) t = 1f;
		return t * t * (3f - 2f * t);
	}

	static float Hash(int x, int y) {
		unchecked {
			int n = x * 374761393 + y * 668265263;
			n = (n ^ (n >> 13)) * 1274126177;
			n = n ^ (n >> 16);
			return (n & 255) / 255f;
		}
	}

	static byte ToByte(float v) {
		if (v < 0f) return 0;
		if (v > 1f) return 255;
		return (byte)(v * 255f + 0.5f);
	}
}
'@

Add-Type -TypeDefinition $csharp -ReferencedAssemblies System.Drawing

$repoRoot = Resolve-Path (Join-Path $PSScriptRoot "..")
$sourceDir = Join-Path $repoRoot "assets\unit-portraits\source"
$size = 1254

$variants = @(
	@{ Id = 111; Source = 101; Material = "Sand"; R = 199; G = 172; B = 120 }
	@{ Id = 112; Source = 102; Material = "Sand"; R = 199; G = 172; B = 120 }
	@{ Id = 113; Source = 103; Material = "Neon"; R = 125; G = 35; B = 65 }
	@{ Id = 114; Source = 104; Material = "Neon"; R = 75; G = 105; B = 155 }
	@{ Id = 115; Source = 105; Material = "Ice"; R = 145; G = 195; B = 215 }
	@{ Id = 116; Source = 106; Material = "Metal"; R = 100; G = 95; B = 85 }
	@{ Id = 117; Source = 107; Material = "Neon"; R = 100; G = 55; B = 145 }
	@{ Id = 118; Source = 108; Material = "Stone"; R = 115; G = 115; B = 105 }
	@{ Id = 119; Source = 109; Material = "Glacier"; R = 105; G = 115; B = 120 }
	@{ Id = 120; Source = 110; Material = "Metal"; R = 85; G = 105; B = 90 }
)

foreach ($variant in $variants) {
	$sourcePath = Join-Path $sourceDir ("{0}.png" -f $variant.Source)
	$destPath = Join-Path $sourceDir ("{0}.png" -f $variant.Id)
	if (-not (Test-Path $sourcePath)) {
		throw "Missing source portrait: $sourcePath"
	}

	[UnitPortraitVariant]::Render(
		$sourcePath,
		$destPath,
		$variant.Material,
		$variant.R,
		$variant.G,
		$variant.B,
		$size
	)
	Write-Host ("{0}.png <- {1}.png {2} {3};{4};{5}" -f $variant.Id, $variant.Source, $variant.Material, $variant.R, $variant.G, $variant.B)
}
