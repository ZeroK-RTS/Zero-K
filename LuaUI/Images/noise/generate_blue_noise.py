#!/usr/bin/env python3
"""Generate a seeded, tileable 64x64 RGBA8 2D blue-noise TGA texture.

Usage:
    python3 generate_blue_noise.py --seed 2026 --output blue_noise_64.tga

Requires Python 3.9+ (standard library only).

Implements Ulichney's (1993) toroidal Void-and-Cluster algorithm independently
for each of the 4 RGBA channels using a periodic Gaussian energy filter.
All four channels (R, G, B, A) contain independent, uniform-histogram [0..255]
blue-noise data (alpha is noise data, not transparency) for screen-space shadow
jitter and lighting dither in Deferred Lights GL4.

Output format:
    Uncompressed 32-bit BGRA Truevision TGA 2.0 (64x64, top-left origin,
    8-bit alpha channel, 18-byte header + 16,384-byte payload + 26-byte footer).
"""
from __future__ import annotations

import argparse
import cmath
import hashlib
import json
import math
import os
from pathlib import Path
import random
import struct
import tempfile
from typing import Any

SIZE = 64
NUM_PIXELS = SIZE * SIZE
SIGMA = 1.9
KERNEL_RADIUS = 16  # exp(-16^2 / (2 * 1.9^2)) < 4e-16 (below float64 epsilon)
INITIAL_FRACTION = 0.1
TGA_HEADER_BYTES = 18
TGA_FOOTER = struct.pack('<II', 0, 0) + b'TRUEVISION-XFILE.\x00'
TGA_TOTAL_BYTES = TGA_HEADER_BYTES + NUM_PIXELS * 4 + len(TGA_FOOTER)


def _build_row_kernel_tables(
    size: int = SIZE, sigma: float = SIGMA, radius: int = KERNEL_RADIUS
) -> tuple[list[list[int]], list[list[float]]]:
    """Precompute 1D wrapped index rows and 2D weights for fast energy updates."""
    inv_two_sigma_sq = 1.0 / (2.0 * sigma * sigma)
    span = range(-radius, radius + 1)
    dx_tables = [[(x + dx) % size for dx in span] for x in range(size)]
    dy_weights = [
        [math.exp(-(dx * dx + dy * dy) * inv_two_sigma_sq) for dx in span]
        for dy in span
    ]
    return dx_tables, dy_weights


def _add_kernel(
    energy: list[float],
    idx: int,
    sign: float,
    dx_tables: list[list[int]],
    dy_weights: list[list[float]],
    size: int = SIZE,
    radius: int = KERNEL_RADIUS,
) -> None:
    """Add or subtract the periodic Gaussian kernel centered at pixel `idx`."""
    py, px = divmod(idx, size)
    xs = dx_tables[px]
    for row_i, dy in enumerate(range(-radius, radius + 1)):
        row_base = ((py + dy) % size) * size
        weights = dy_weights[row_i]
        if sign > 0.0:
            for x, w in zip(xs, weights):
                energy[row_base + x] += w
        else:
            for x, w in zip(xs, weights):
                energy[row_base + x] -= w


def _find_cluster(pattern: bytearray, energy: list[float]) -> int:
    """Return index of the 1-pixel with highest local energy (tightest cluster)."""
    best_idx = -1
    best_val = -1.0
    for i, bit in enumerate(pattern):
        if bit:
            val = energy[i]
            if val > best_val:
                best_val = val
                best_idx = i
    return best_idx


def _find_void(pattern: bytearray, energy: list[float]) -> int:
    """Return index of the 0-pixel with lowest local energy (largest void)."""
    best_idx = -1
    best_val = float('inf')
    for i, bit in enumerate(pattern):
        if not bit:
            val = energy[i]
            if val < best_val:
                best_val = val
                best_idx = i
    return best_idx


def generate_channel_void_and_cluster(
    rng: random.Random,
    dx_tables: list[list[int]],
    dy_weights: list[list[float]],
    size: int = SIZE,
) -> list[int]:
    """Generate one tileable 64x64 8-bit blue-noise channel via Void-and-Cluster."""
    n = size * size
    initial_ones = max(1, int(n * INITIAL_FRACTION))
    half = n // 2

    # Phase 0: build and relax initial binary pattern to uniform blue-noise prototype.
    pattern = bytearray(n)
    energy = [0.0] * n
    for idx in rng.sample(range(n), initial_ones):
        pattern[idx] = 1
        _add_kernel(energy, idx, 1.0, dx_tables, dy_weights, size)

    max_relax_steps = n * 4
    for _ in range(max_relax_steps):
        cluster_idx = _find_cluster(pattern, energy)
        pattern[cluster_idx] = 0
        _add_kernel(energy, cluster_idx, -1.0, dx_tables, dy_weights, size)
        void_idx = _find_void(pattern, energy)
        pattern[void_idx] = 1
        _add_kernel(energy, void_idx, 1.0, dx_tables, dy_weights, size)
        if void_idx == cluster_idx:
            break

    ranks = [-1] * n

    # Phase 1: assign ranks (initial_ones - 1) down to 0 by removing tightest clusters.
    p1 = bytearray(pattern)
    e1 = list(energy)
    for rank in range(initial_ones - 1, -1, -1):
        idx = _find_cluster(p1, e1)
        p1[idx] = 0
        _add_kernel(e1, idx, -1.0, dx_tables, dy_weights, size)
        ranks[idx] = rank

    # Phase 2: assign ranks initial_ones up to (n // 2 - 1) by filling largest voids.
    p2 = bytearray(pattern)
    e2 = list(energy)
    for rank in range(initial_ones, half):
        idx = _find_void(p2, e2)
        p2[idx] = 1
        _add_kernel(e2, idx, 1.0, dx_tables, dy_weights, size)
        ranks[idx] = rank

    # Phase 3: invert the half-filled pattern and remove tightest clusters for symmetry.
    # For a periodic kernel, energy(1 - p) = total_kernel_sum - energy(p).
    kernel_sum = sum(sum(row) for row in dy_weights)
    p3 = bytearray(1 - b for b in p2)
    e3 = [kernel_sum - val for val in e2]
    for rank in range(half, n):
        idx = _find_cluster(p3, e3)
        p3[idx] = 0
        _add_kernel(e3, idx, -1.0, dx_tables, dy_weights, size)
        ranks[idx] = rank

    # Map ranks 0..4095 uniformly onto 0..255 (exactly 16 pixels per byte level).
    return [(r * 256) // n for r in ranks]


def generate_rgba(seed: int) -> list[list[int]]:
    """Generate 4 independent seeded RGBA blue-noise channels."""
    if not 0 <= seed < 2**64:
        raise ValueError('Seed must be an unsigned 64-bit integer.')
    dx_tables, dy_weights = _build_row_kernel_tables()
    channels: list[list[int]] = []
    for ch in range(4):
        ch_seed = int.from_bytes(
            hashlib.sha256(f'{seed}:blue_noise_64:ch{ch}'.encode('ascii')).digest()[:8],
            'little',
        )
        rng = random.Random(ch_seed)
        channels.append(generate_channel_void_and_cluster(rng, dx_tables, dy_weights))
    return channels


def encode_tga_rgba(channels: list[list[int]], size: int = SIZE) -> bytes:
    """Encode 4 channels [R, G, B, A] as uncompressed 32-bit BGRA TGA 2.0."""
    if len(channels) != 4 or any(len(c) != size * size for c in channels):
        raise ValueError('Expected 4 channels of size*size values.')
    header = struct.pack(
        '<BBBHHBHHHHBB',
        0,     # ID length
        0,     # color map type (none)
        2,     # image type (uncompressed true-color)
        0,     # color map first entry
        0,     # color map length
        0,     # color map entry size
        0,     # X origin
        0,     # Y origin
        size,  # width
        size,  # height
        32,    # bits per pixel (BGRA8)
        0x28,  # descriptor: 8 alpha bits + top-left origin (bit 5)
    )
    r_ch, g_ch, b_ch, a_ch = channels
    payload = bytearray(size * size * 4)
    for i in range(size * size):
        off = i * 4
        payload[off] = b_ch[i]
        payload[off + 1] = g_ch[i]
        payload[off + 2] = r_ch[i]
        payload[off + 3] = a_ch[i]
    return header + bytes(payload) + TGA_FOOTER


def decode_tga_rgba(data: bytes, size: int = SIZE) -> list[list[int]]:
    """Decode and validate an uncompressed 32-bit BGRA TGA 2.0 image."""
    if len(data) != TGA_TOTAL_BYTES:
        raise ValueError(f'Expected {TGA_TOTAL_BYTES} bytes; found {len(data)}.')
    fields = struct.unpack('<BBBHHBHHHHBB', data[:TGA_HEADER_BYTES])
    if fields != (0, 0, 2, 0, 0, 0, 0, 0, size, size, 32, 0x28):
        raise ValueError(f'Unexpected TGA header fields: {fields}.')
    if data[-len(TGA_FOOTER):] != TGA_FOOTER:
        raise ValueError('Missing or invalid TGA 2.0 footer.')
    payload = data[TGA_HEADER_BYTES : TGA_HEADER_BYTES + size * size * 4]
    r_ch = [0] * (size * size)
    g_ch = [0] * (size * size)
    b_ch = [0] * (size * size)
    a_ch = [0] * (size * size)
    for i in range(size * size):
        off = i * 4
        b_ch[i] = payload[off]
        g_ch[i] = payload[off + 1]
        r_ch[i] = payload[off + 2]
        a_ch[i] = payload[off + 3]
    return [r_ch, g_ch, b_ch, a_ch]


def _fft_1d(seq: list[complex]) -> list[complex]:
    """Radix-2 Cooley-Tukey 1D FFT for power-of-two lengths."""
    n = len(seq)
    if n <= 1:
        return list(seq)
    even = _fft_1d(seq[0::2])
    odd = _fft_1d(seq[1::2])
    factor_step = -2j * math.pi / n
    out = [0j] * n
    half = n // 2
    for k in range(half):
        twiddle = cmath.exp(factor_step * k) * odd[k]
        out[k] = even[k] + twiddle
        out[k + half] = even[k] - twiddle
    return out


def _radial_power_spectrum(channel: list[int], size: int = SIZE) -> dict[str, float]:
    """Compute 2D FFT low-vs-high radial power ratio to verify blue-noise spectrum."""
    mean = sum(channel) / len(channel)
    rows = [
        _fft_1d([complex(channel[y * size + x] - mean) for x in range(size)])
        for y in range(size)
    ]
    cols = [
        _fft_1d([rows[y][x] for y in range(size)])
        for x in range(size)
    ]
    low_powers: list[float] = []
    mid_powers: list[float] = []
    high_powers: list[float] = []
    half = size // 2
    for x in range(size):
        fx = x if x <= half else x - size
        for y in range(size):
            fy = y if y <= half else y - size
            r = math.hypot(fx, fy)
            if r == 0.0:
                continue
            power = abs(cols[x][y]) ** 2 / (size * size)
            if r <= 6.0:
                low_powers.append(power)
            elif r <= 14.0:
                mid_powers.append(power)
            else:
                high_powers.append(power)
    low_mean = sum(low_powers) / len(low_powers)
    mid_mean = sum(mid_powers) / len(mid_powers)
    high_mean = sum(high_powers) / len(high_powers)
    return {
        'low_freq_mean_power_r_le_6': low_mean,
        'mid_freq_mean_power_6_lt_r_le_14': mid_mean,
        'high_freq_mean_power_r_gt_14': high_mean,
        'low_to_high_power_ratio': low_mean / high_mean,
    }


def statistics(channels: list[list[int]], size: int = SIZE) -> dict[str, Any]:
    """Compute histogram, wrap-seam, correlation, and FFT spectral checks."""
    n = size * size
    ch_stats: dict[str, Any] = {}
    means: list[float] = []
    stds: list[float] = []
    for name, ch in zip('RGBA', channels):
        mean = sum(ch) / n
        var = sum((v - mean) ** 2 for v in ch) / n
        std = math.sqrt(var)
        means.append(mean)
        stds.append(std)
        hist = [0] * 256
        for v in ch:
            hist[v] += 1
        dx_int = math.sqrt(
            sum(
                (ch[y * size + x + 1] - ch[y * size + x]) ** 2
                for y in range(size)
                for x in range(size - 1)
            )
            / (size * (size - 1))
        )
        dx_wrap = math.sqrt(
            sum((ch[y * size] - ch[y * size + size - 1]) ** 2 for y in range(size)) / size
        )
        dy_int = math.sqrt(
            sum(
                (ch[(y + 1) * size + x] - ch[y * size + x]) ** 2
                for y in range(size - 1)
                for x in range(size)
            )
            / ((size - 1) * size)
        )
        dy_wrap = math.sqrt(
            sum((ch[x] - ch[(size - 1) * size + x]) ** 2 for x in range(size)) / size
        )
        ch_stats[name] = {
            'minimum': min(ch),
            'maximum': max(ch),
            'mean': mean,
            'standard_deviation': std,
            'histogram_min_count': min(hist),
            'histogram_max_count': max(hist),
            'interior_neighbor_rms': {'x': dx_int, 'y': dy_int},
            'wrap_neighbor_rms': {'x': dx_wrap, 'y': dy_wrap},
            'spectrum': _radial_power_spectrum(ch, size),
        }

    corr: list[list[float]] = []
    for i in range(4):
        row: list[float] = []
        for j in range(4):
            cov = sum(
                (channels[i][k] - means[i]) * (channels[j][k] - means[j])
                for k in range(n)
            ) / n
            row.append(cov / (stds[i] * stds[j]))
        corr.append(row)

    return {'channels': ch_stats, 'channel_correlation': corr}


def validate_statistics(stats: dict[str, Any]) -> None:
    """Fail fast if generated channels violate uniformity, spectrum, or independence."""
    expected_count = NUM_PIXELS // 256
    for name, info in stats['channels'].items():
        if info['histogram_min_count'] != expected_count or info['histogram_max_count'] != expected_count:
            raise ValueError(f'Channel {name} histogram is not uniform.')
        ratio = info['spectrum']['low_to_high_power_ratio']
        if ratio > 0.05:
            raise ValueError(f'Channel {name} low-to-high power ratio too high: {ratio:.4f}')
    corr = stats['channel_correlation']
    for i in range(4):
        for j in range(4):
            if i != j and abs(corr[i][j]) > 0.08:
                raise ValueError(f'Channels {i},{j} correlation too high: {corr[i][j]:.4f}')


def atomic_write(path: Path, data: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = None
    try:
        with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as file:
            temporary = Path(file.name)
            file.write(data)
            file.flush()
            os.fsync(file.fileno())
        os.replace(temporary, path)
    finally:
        if temporary is not None and temporary.exists():
            temporary.unlink()


def main() -> None:
    parser = argparse.ArgumentParser(
        description=__doc__,
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    parser.add_argument('--seed', type=int, default=2026)
    parser.add_argument('--output', '-o', type=Path, default=Path('blue_noise_64.tga'))
    parser.add_argument('--report', type=Path, help='Optional JSON validation report.')
    parser.add_argument('--overwrite', action='store_true')
    args = parser.parse_args()

    destinations = [args.output] + ([args.report] if args.report is not None else [])
    if len({p.resolve() for p in destinations}) != len(destinations):
        parser.error('Output and report paths must be different.')
    for path in destinations:
        if path.exists() and not args.overwrite:
            parser.error(f'{path} exists; choose another name or use --overwrite.')

    try:
        channels = generate_rgba(args.seed)
        stats = statistics(channels)
        validate_statistics(stats)
        data = encode_tga_rgba(channels)
        atomic_write(args.output, data)

        reloaded = decode_tga_rgba(args.output.read_bytes())
        if reloaded != channels:
            raise ValueError('Saved TGA failed round-trip pixel validation.')

        if args.report is not None:
            report = {
                'algorithm': 'Ulichney (1993) toroidal Void-and-Cluster',
                'seed': args.seed,
                'sigma': SIGMA,
                'kernel_radius': KERNEL_RADIUS,
                'dimensions_xy': [SIZE, SIZE],
                'format': 'Uncompressed 32-bit BGRA TGA 2.0 (top-left origin)',
                'file_size_bytes': len(data),
                'output_sha256': hashlib.sha256(data).hexdigest(),
                'statistics': stats,
            }
            atomic_write(args.report, (json.dumps(report, indent=2) + '\n').encode('utf-8'))

        ratios = [
            f"{name}={stats['channels'][name]['spectrum']['low_to_high_power_ratio']:.4f}"
            for name in 'RGBA'
        ]
        print(f'Created {args.output}: {len(data):,} bytes; seed {args.seed}.')
        print(f'Validated: uniform 0..255 histograms, TGA round-trip OK, FFT low/high ratios: {", ".join(ratios)}')
    except (OSError, ValueError) as error:
        parser.exit(1, f'Error: {error}\n')


if __name__ == '__main__':
    main()
