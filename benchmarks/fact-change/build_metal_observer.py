#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""Build an isolated timestamp-observing copy of an existing Kontinuum Metal substrate."""
import argparse
from pathlib import Path
import subprocess


def instrument_prefill_stages(source):
    """Sample each class of dispatch in the existing command buffer, on the 2048 HTTP shape."""
    def before(marker, addition):
        nonlocal source
        if source.count(marker) != 1:
            raise RuntimeError(f"Expected one stage marker: {marker}")
        source = source.replace(marker, addition + marker)

    before("static kont_metal_ticket_t submit_locked(",
           Path(__file__).with_name("prefill_stages.m.inc").read_text() + "\n")
    enc = "        id<MTLComputeCommandEncoder> active_enc = nil;\n"
    before(enc, "        KontPrefillSamples *samples = "
           "((B == 2047 && !compute_logits) || (B == 1 && compute_logits && positions[0] == 2047))"
           " ? begin_prefill_samples(cb) : nil;\n")
    source = source.replace(enc, enc + '        begin_prefill_stage(samples, cb, &active_enc, 0, "embed");\n')
    sites = [
        ("            encode_rmsnorm(rt, cb, &active_enc, mc->buf_X, ml->rms_att", "norm_att"),
        ("            /* Only K/V survive", "qkv"),
        ("            {\n                host_rope_params_t rp", "rope_kv"),
        ("                const uint32_t kv_mul = m->n_heads", "attention"),
        ("            encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->wo", "out_projection"),
        ("            {\n                id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);\n"
         "                [enc setComputePipelineState:rt->pso_residual_add];\n"
         "                [enc setBuffer:mc->buf_X   ", "residual_norm"),
        ("            encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->w_gate", "gate_up"),
        ("            {\n                id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);\n"
         "                [enc setComputePipelineState:rt->pso_swiglu];", "swiglu"),
        ("            encode_gemm(rt, mc, cb, &active_enc, mc->buf_HB, ml->w_down", "down"),
        ("            {\n                id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);\n"
         "                [enc setComputePipelineState:rt->pso_residual_add];\n"
         "                [enc setBuffer:mc->buf_X  offset:", "residual"),
    ]
    for marker, stage in sites:
        if stage == "gate_up" and "            const bool fuse_gate_up =" in source:
            marker = "            const bool fuse_gate_up ="
        if stage == "swiglu" and "            const bool fuse_gate_up =" in source and marker not in source:
            marker = "\n".join("    " + line for line in marker.splitlines())
        before(marker, f'            begin_prefill_stage(samples, cb, &active_enc, l, "{stage}");\n'
               + ("                enc = active_enc;\n" if stage == "attention" else ""))
    before("            encode_rmsnorm(rt, cb, &active_enc, mc->buf_X, mc->rms_final",
           '            begin_prefill_stage(samples, cb, &active_enc, m->n_layers, "lm_head");\n')
    before("        int32_t had_err = slot->cb.status", "        report_prefill_samples(slot->cb, slot->batch_len);\n")
    return source


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--logits-probe", action="store_true",
                        help="Expose the last logits buffer, device time and actual MPS call count to a serial benchmark")
    parser.add_argument("--metal-dir", type=Path, help="Build both Metal objects from this source snapshot")
    parser.add_argument("--stage-probe", action="store_true",
                        help="Record GPU encoder counters on the 2047-row wave and its first output row")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[2]
    native = root / ".gerbil/runtime"
    out = args.output.resolve()
    if out == native:
        parser.error("choose a separate benchmark output directory")
    out.mkdir(exist_ok=True, parents=True)
    metal = (args.metal_dir or root / "csrc/metal").resolve()
    source = (metal / "kontinuum_metal_exec.m").read_text()
    marker = "        if (compute_logits) {\n            memcpy(bc->out_tokens"
    async_slots = any(name in source for name in
                      ("int32_t kont_metal_batch_await(", "int32_t kont_metal_batch_await_ticket("))
    if async_slots:
        marker = "        int32_t ran = had_err ? 0 : slot->batch_len;"
    if source.count(marker) != 1:
        raise RuntimeError("Metal completion site changed; inspect before measuring")
    cb = "slot->cb" if async_slots else "cb"
    fields = ("slot->batch_len, ((uint32_t *)slot->buf_positions.contents)[0], "
              "((uint32_t *)slot->buf_positions.contents)[slot->batch_len-1], "
              "((uint32_t *)slot->buf_has_mask.contents)[0], slot->compute_logits"
              if async_slots else "B, positions[0], positions[B-1], has_mask[0], compute_logits")
    observer = (f'        fprintf(stderr, "AUDIT_GPU %u %u %u %u %d %.9f %.9f\\n", {fields}, '
                f'{cb}.GPUStartTime, {cb}.GPUEndTime);\n')
    if args.logits_probe:
        # Older snapshots execute all seven projections on the last prefill layer.
        # Current snapshots stop immediately after writing that layer's K/V.
        skips_mps_tail = "if (!compute_logits && l + 1u == m->n_layers)" in source
        tail_probe = "uint32_t kont_probe_mps_skips_tail(void) { return %d; }\n" % skips_mps_tail
        gemm = "static void encode_gemm("
        batch = "    const uint32_t B  = bc->cur_batch;"
        tile = "[enc setComputePipelineState:strict_tile];"
        legacy_tile = "[enc setComputePipelineState:rt->pso_gemm_f16_strict_tile];"
        final_query = "            if (!kv_only)"
        extra_probes, resets, insertions = [], [], {}
        if final_query in source:
            extra_probes.append(("kv_only_count", "kv_only_count"))
            insertions[final_query] = "            audit_kv_only_count += kv_only;\n" + final_query
        if tile in source:
            extra_probes.append(("paired_count", "paired_tiles"))
            insertions[tile] = "++audit_tile_count; audit_paired_count += row_pairs; " + tile
        elif legacy_tile in source:
            insertions[legacy_tile] = "++audit_tile_count; " + legacy_tile

        gate_tile = "[enc setComputePipelineState:rt->pso_gate_up_strict];"
        if gate_tile in source:
            extra_probes.append(("gate_tiles", "gate_tiles"))
            insertions[gate_tile] = "++audit_gate_tiles; ++audit_tile_count; " + gate_tile
            if "pso_pack_gate_up" in source:
                pack = "[enc setComputePipelineState:rt->pso_pack_gate_up];"
                extra_probes.append(("gate_packs", "gate_packs"))
                insertions[pack] = "++audit_gate_packs; " + pack

        declarations = [tail_probe, "static uint32_t audit_mps_count, audit_tile_count;"]
        for counter, probe in extra_probes:
            declarations.extend([f"static uint32_t audit_{counter};",
                                 f"uint32_t kont_probe_{probe}(void) {{ return audit_{counter}; }}"])
            resets.append(f"    audit_{counter} = 0;")
        insertions[gemm] = "\n".join(declarations) + """
uint32_t kont_probe_tile_count(void) { return audit_tile_count; }
static double audit_last_gpu_ms;
uint32_t kont_probe_mps_count(void) { return audit_mps_count; }
double kont_probe_gpu_ms(void) { return audit_last_gpu_ms; }
const float *kont_probe_logits(const kont_metal_ctx_t *mc) { return mc->buf_logits.contents; }
static void encode_gemm("""
        insertions[batch] = "\n".join([*resets, "    audit_mps_count = audit_tile_count = 0;", batch])
        mps = "            [mm encodeToCommandBuffer:cb"
        insertions[mps] = "            ++audit_mps_count;\n" + mps
        for site, replacement in insertions.items():
            if source.count(site) != 1:
                raise RuntimeError(f"Check the FP16 MPS probe site: {site}")
            source = source.replace(site, replacement)
        observer = f"        audit_last_gpu_ms = 1000.0 * ({cb}.GPUEndTime - {cb}.GPUStartTime);\n"
    copy = out / "kontinuum_metal_exec.m"
    if args.stage_probe:
        if args.logits_probe:
            parser.error("use a separate build for numerical qualification")
        source = instrument_prefill_stages(source)
    copy.write_text(source.replace(marker, observer + "\n" + marker))
    names = ["topology", "arena", "scheduler", "transformer", "safetensors",
             "q4_loader", "bpe_loader", "bpe_encode"]
    objects = [str(native / f"kontinuum_{name}.o") for name in names]
    for unit in (metal / "kontinuum_metal_runtime.m", copy):
        obj = out / (unit.stem + ".o")
        subprocess.run(["/usr/bin/cc", "-O3", "-fobjc-arc", "-fPIC", "-DKONT_ENABLE_METAL",
                        "-I" + str(root / "csrc"), "-I" + str(metal),
                        "-c", str(unit), "-o", str(obj)], check=True)
        objects.append(str(obj))
    library = str(out / "libkontinuum_substrate.dylib")
    subprocess.run(["/usr/bin/cc", "-shared", *objects,
                    "-framework", "Accelerate", "-framework", "Metal",
                    "-framework", "MetalPerformanceShaders", "-framework", "Foundation",
                    "-lm", "-install_name", library, "-o", library], check=True)


if __name__ == "__main__":
    main()
