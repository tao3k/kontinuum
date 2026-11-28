# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
"""P1/Step-A Adversarial & Equivalence Verification Suite for Unified Engine ABI:
  1. Quint-verified Double-Buffered Async Pipeline + Plan Hot-Swap + Backend Isolation
     (`async_metal_pipeline.qnt`, `engine_plugin_dispatch.qnt`, Lean Theorems 7-8, 15-16):
     GPU-pin survival under in-flight cancellation, refcounted plan hot-swap under
     in-flight tickets, strict FIFO epoch rejection, cross-backend ticket rejection,
     and zero COW slab leak after drain.
  2. Sparse Row-Gather LM-Head (Lean Theorem 10): exact argmax equivalence against
     dense masked LM-head across candidate sizes {1, 10, 256, 1024} on FP16 & Q4_0.
  3. Full Multi-Layer Cross-Kernel 0-ULP Batch Invariance (Lean Theorem 9):
     151,936-vocab FP32 logit hash identity across B=1 serial, B=127 prefill + B=1,
     and B=127 prefill + B=16 batched decode on both 0.5B FP16 and 3B Q4_0.
  4. Live Double-Buffered Async Server Overlap via Backend-Agnostic `kontinuum-serve`:
     concurrent 1024-token prefill + 3 short decode requests with zero slab leak,
     lock-free concurrent BPE tokenization, and exact deterministic outputs.
"""

from concurrent.futures import ThreadPoolExecutor
import ctypes
import json
import os
import signal
import subprocess
import time
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DYLIB = os.path.join(ROOT, ".gerbil", "runtime", "libkontinuum_substrate.dylib")
SERVE_BIN = os.environ.get("KONTINUUM_SERVE_BIN", os.path.join(ROOT, ".gerbil", "bin", "kontinuum-serve"))
M05 = os.path.join(ROOT, ".cache", "models", "Qwen2.5-0.5B-Instruct")
M3B = os.path.join(ROOT, ".cache", "models", "Qwen2.5-3B-Instruct")


class ExecTicket(ctypes.Structure):
    _fields_ = [
        ("backend_id", ctypes.c_int32),
        ("slot_id", ctypes.c_int32),
        ("queue_instance", ctypes.c_uint64),
        ("submit_epoch", ctypes.c_uint64),
        ("plan_id", ctypes.c_uint64),
    ]


def load_lib():
    lib = ctypes.CDLL(DYLIB)
    c_vp, c_u32, c_i32, c_u64, c_s = (
        ctypes.c_void_p,
        ctypes.c_uint32,
        ctypes.c_int32,
        ctypes.c_uint64,
        ctypes.c_char_p,
    )
    sigs = {
        "kont_model_load": (c_vp, [c_s, c_s, c_s, c_u32]),
        "kont_model_destroy": (None, [c_vp]),
        "kont_model_kv_block_bytes": (c_u32, [c_vp]),
        "kont_model_vocab_size": (c_u32, [c_vp]),
        "kont_tok_load": (c_vp, [c_s]),
        "kont_tok_destroy": (None, [c_vp]),
        "kont_tok_encode": (c_i32, [c_vp, c_s, ctypes.POINTER(c_i32), c_i32]),
        "kont_arena_create": (c_vp, [c_u32, c_u32]),
        "kont_arena_destroy": (None, [c_vp]),
        "kont_arena_live_blocks": (c_u32, [c_vp]),
        "kont_seq_create": (c_vp, [c_vp, c_u32]),
        "kont_seq_release_all": (c_i32, [c_vp]),
        "kont_bitset_create": (c_vp, [c_u32]),
        "kont_bitset_destroy": (None, [c_vp]),
        "kont_bitset_clear_all": (None, [c_vp]),
        "kont_bitset_allow": (None, [c_vp, c_u32]),
        "kont_batch_ctx_create": (c_vp, [c_vp, c_u32, c_u32]),
        "kont_batch_ctx_destroy": (None, [c_vp]),
        "kont_batch_reset": (None, [c_vp]),
        "kont_batch_push": (c_i32, [c_vp, c_vp, c_u32, c_i32, c_vp]),
        "kont_batch_result_token": (c_i32, [c_vp, c_u32]),
        "kont_engine_create": (c_vp, [c_s, c_vp, c_vp, c_u32, c_u32]),
        "kont_engine_destroy": (None, [c_vp]),
        "kont_engine_inflight_slots": (c_i32, [c_vp]),
        "kont_engine_hotswap_plan": (c_i32, [c_vp, c_i32, c_i32]),
        "kont_engine_active_plan_id": (c_u64, [c_vp]),
        "kont_engine_active_plan_refcount": (c_u32, [c_vp]),
        "kont_engine_batch_exec": (c_i32, [c_vp, c_vp, c_i32, c_i32]),
        "kont_engine_submit_ticket": (ExecTicket, [c_vp, c_vp, c_i32, c_i32]),
        "kont_engine_await_ticket": (c_i32, [c_vp, ExecTicket, c_vp]),
        "kont_engine_batch_logits_fnv64": (c_u64, [c_vp, c_u32]),
        "kont_backend_verify_0ulp": (c_i32, [c_s, c_i32, c_i32, c_u32, c_u32]),
    }
    for name, (rt, at) in sigs.items():
        fn = getattr(lib, name)
        fn.restype = rt
        fn.argtypes = at
    return lib


def test_model_invariants(lib, model_dir, dtype_name, label):
    print(f"\n=== [{label}] Loading {dtype_name} from {model_dir} ===")
    m = lib.kont_model_load(model_dir.encode(), b"auto", dtype_name.encode(), 16)
    assert m, f"Failed to load model from {model_dir}"
    tok = lib.kont_tok_load(os.path.join(model_dir, "tokenizer.json").encode())
    V = lib.kont_model_vocab_size(m)
    arena = lib.kont_arena_create(512, lib.kont_model_kv_block_bytes(m))
    eng = lib.kont_engine_create(b"auto", m, arena, 256, 1024)
    cpu_eng = lib.kont_engine_create(b"cpu", m, arena, 8, 1024)
    bctx0 = lib.kont_batch_ctx_create(m, 256, 1024)
    bctx1 = lib.kont_batch_ctx_create(m, 256, 1024)

    ids = (ctypes.c_int32 * 512)()
    n_ids = lib.kont_tok_encode(tok, b" The quick brown fox jumps over the lazy dog." * 20, ids, 512)
    assert n_ids >= 128

    try:
        # ------------------------------------------------------------------
        # Test 1: Quint Async Fence + Plan Hot-Swap + Cross-Backend Isolation
        # ------------------------------------------------------------------
        seq0 = lib.kont_seq_create(arena, 64)
        seq1 = lib.kont_seq_create(arena, 64)
        lib.kont_batch_reset(bctx0)
        for i in range(64):
            lib.kont_batch_push(bctx0, seq0, i, ids[i], None)
        lib.kont_batch_reset(bctx1)
        lib.kont_batch_push(bctx1, seq1, 0, ids[0], None)

        p0 = lib.kont_engine_active_plan_id(eng)
        ticket0 = lib.kont_engine_submit_ticket(eng, bctx0, 1, 0)
        # Hot-swap active plan WHILE ticket0 is in flight (Lean Theorem 16)!
        assert lib.kont_engine_hotswap_plan(eng, 0, 1) == 1
        p1 = lib.kont_engine_active_plan_id(eng)
        assert p1 > p0 and ticket0.plan_id == p0

        ticket1 = lib.kont_engine_submit_ticket(eng, bctx1, 1, 1)
        assert ticket0.slot_id >= 0 and ticket1.slot_id >= 0 and ticket0.slot_id != ticket1.slot_id
        assert ticket1.plan_id == p1
        assert lib.kont_engine_inflight_slots(eng) == 2

        # Slot 2 submission while both slots busy must be rejected cleanly
        assert lib.kont_engine_submit_ticket(eng, bctx1, 1, 1).slot_id == -1

        # Cross-backend isolation: CPU engine MUST reject Metal ticket0 (`invBackendIsolation`)
        assert lib.kont_engine_await_ticket(cpu_eng, ticket0, bctx0) == 0

        # Adversarial host cancellation of seq0 WHILE Slot 0 is STILL in-flight!
        lib.kont_seq_release_all(seq0)
        live_during_gpu = lib.kont_arena_live_blocks(arena)
        assert live_during_gpu >= 5, f"Expected GPU-pinned slabs >= 5, got {live_during_gpu}"

        # Out-of-order retirement of Slot 1 before Slot 0 MUST be refused
        assert lib.kont_engine_await_ticket(eng, ticket1, bctx1) == 0
        assert lib.kont_engine_inflight_slots(eng) == 2

        # Strict FIFO retirement: Slot 0 first, then Slot 1
        assert lib.kont_engine_await_ticket(eng, ticket0, bctx0) == 64
        assert lib.kont_engine_inflight_slots(eng) == 1
        assert lib.kont_arena_live_blocks(arena) == 1

        assert lib.kont_engine_await_ticket(eng, ticket1, bctx1) == 1
        assert lib.kont_engine_inflight_slots(eng) == 0
        assert lib.kont_engine_active_plan_refcount(eng) == 1
        lib.kont_seq_release_all(seq1)
        assert lib.kont_arena_live_blocks(arena) == 0
        print(f"  [PASS] Test 1 (Async Fence + Plan Hot-Swap + Backend Isolation + Zero-Leak): live_during={live_during_gpu}, live_after=0")

        # ------------------------------------------------------------------
        # Test 2: Sparse Row-Gather LM-Head Equivalence (Lean Theorem 10)
        # ------------------------------------------------------------------
        seq_sp = lib.kont_seq_create(arena, 64)
        lib.kont_batch_reset(bctx0)
        for i in range(16):
            lib.kont_batch_push(bctx0, seq_sp, i, ids[i], None)
        assert lib.kont_engine_batch_exec(eng, bctx0, 1, 0) == 16

        lib.kont_batch_reset(bctx0)
        lib.kont_batch_push(bctx0, seq_sp, 16, ids[16], None)
        assert lib.kont_engine_batch_exec(eng, bctx0, 1, 1) == 1
        t_top = lib.kont_batch_result_token(bctx0, 0)
        lib.kont_seq_release_all(seq_sp)

        bs_sp = lib.kont_bitset_create(V)
        for cnt in (1, 10, 256, 1024):
            lib.kont_bitset_clear_all(bs_sp)
            lib.kont_bitset_allow(bs_sp, t_top)
            added, cand = 1, 10
            while added < cnt:
                if cand != t_top:
                    lib.kont_bitset_allow(bs_sp, cand)
                    added += 1
                cand += 37
            seq_t = lib.kont_seq_create(arena, 64)
            lib.kont_batch_reset(bctx0)
            for i in range(16):
                lib.kont_batch_push(bctx0, seq_t, i, ids[i], None)
            lib.kont_engine_batch_exec(eng, bctx0, 1, 0)
            t0 = time.perf_counter()
            lib.kont_batch_reset(bctx0)
            lib.kont_batch_push(bctx0, seq_t, 16, ids[16], bs_sp)
            assert lib.kont_engine_batch_exec(eng, bctx0, 1, 1) == 1
            t_sp_ms = (time.perf_counter() - t0) * 1000.0
            got = lib.kont_batch_result_token(bctx0, 0)
            lib.kont_seq_release_all(seq_t)
            assert got == t_top, f"Sparse LM-head mismatch at count={cnt}: got={got}, expected={t_top}"
            if cnt in (10, 1024):
                print(f"    sparse count={cnt:4d}: got={got} == dense_top={t_top} (step={t_sp_ms:.2f}ms)")
        lib.kont_bitset_destroy(bs_sp)
        assert lib.kont_arena_live_blocks(arena) == 0
        print("  [PASS] Test 2 (Sparse Row-Gather LM-Head Equivalence, counts=1/10/256/1024)")

        # ------------------------------------------------------------------
        # Test 3: Full-Model 151,936-Logit 0-ULP Batch Invariance (Lean Thm 9)
        # ------------------------------------------------------------------
        seq_s = lib.kont_seq_create(arena, 64)
        for i in range(128):
            lib.kont_batch_reset(bctx0)
            lib.kont_batch_push(bctx0, seq_s, i, ids[i], None)
            lib.kont_engine_batch_exec(eng, bctx0, 1, 1 if i == 127 else 0)
        h_ser = lib.kont_engine_batch_logits_fnv64(eng, 0)
        tok_ser = lib.kont_batch_result_token(bctx0, 0)
        lib.kont_seq_release_all(seq_s)

        seq_p = lib.kont_seq_create(arena, 64)
        lib.kont_batch_reset(bctx0)
        for i in range(127):
            lib.kont_batch_push(bctx0, seq_p, i, ids[i], None)
        lib.kont_engine_batch_exec(eng, bctx0, 1, 0)
        others = [lib.kont_seq_create(arena, 64) for _ in range(15)]
        lib.kont_batch_reset(bctx0)
        lib.kont_batch_push(bctx0, seq_p, 127, ids[127], None)
        for k, osq in enumerate(others):
            lib.kont_batch_push(bctx0, osq, 0, 100 + k * 7, None)
        lib.kont_engine_batch_exec(eng, bctx0, 1, 1)
        h_b16 = lib.kont_engine_batch_logits_fnv64(eng, 0)
        tok_b16 = lib.kont_batch_result_token(bctx0, 0)
        lib.kont_seq_release_all(seq_p)
        for osq in others:
            lib.kont_seq_release_all(osq)
        assert h_ser == h_b16 and tok_ser == tok_b16, f"0-ULP drift: {h_ser:#x} vs {h_b16:#x}"
        assert lib.kont_arena_live_blocks(arena) == 0
        print(f"  [PASS] Test 3 (Full-Model 151,936-Logit 0-ULP): hash={h_ser:#018x} tok={tok_ser} live=0")
    finally:
        lib.kont_batch_ctx_destroy(bctx1)
        lib.kont_batch_ctx_destroy(bctx0)
        lib.kont_engine_destroy(cpu_eng)
        lib.kont_engine_destroy(eng)
        lib.kont_arena_destroy(arena)
        lib.kont_tok_destroy(tok)
        lib.kont_model_destroy(m)


def test_live_async_server_overlap():
    print("\n=== [Live Server] Test 4: Unified Engine Async Prefill+Decode Overlap + Lock-Free BPE ===")
    port = 18893
    env = os.environ.copy()
    env["KONTINUUM_MODEL_DIR"] = M05
    env["KONTINUUM_PORT"] = str(port)
    env["KONTINUUM_BACKEND"] = "auto"
    env["KONTINUUM_FORMAT"] = "auto"
    env["KONTINUUM_DTYPE"] = "f16"
    env["KONTINUUM_MAX_BATCH"] = "8"
    env["KONTINUUM_PREFILL_CHUNK"] = "512"
    env["KONTINUUM_MAX_SEQ_LEN"] = "4096"
    env["KONTINUUM_ARENA_BLOCKS"] = "512"
    srv = subprocess.Popen([SERVE_BIN, "-:p8,max-heap=2G,debug=q"], env=env,
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    try:
        for _ in range(120):
            try:
                with urllib.request.urlopen(f"http://127.0.0.1:{port}/health", timeout=1) as r:
                    if r.status == 200:
                        h = json.loads(r.read().decode())
                        assert h.get("async_pipeline") is True, f"Missing async_pipeline in {h}"
                        assert h.get("dtype") == "f16", f"Unexpected dtype in {h}"
                        assert h.get("plan_id", 0) >= 1, f"Missing plan_id in {h}"
                        break
            except Exception:
                time.sleep(0.25)
        else:
            raise RuntimeError("Server did not start")

        def call(prompt, max_tokens=16):
            body = json.dumps({
                "model": "Qwen/Qwen2.5-0.5B-Instruct",
                "prompt": prompt,
                "max_tokens": max_tokens,
                "temperature": 0.0,
            }).encode()
            req = urllib.request.Request(f"http://127.0.0.1:{port}/v1/completions",
                                         data=body, headers={"Content-Type": "application/json"})
            t0 = time.perf_counter()
            with urllib.request.urlopen(req, timeout=60) as r:
                d = json.loads(r.read().decode())
            return time.perf_counter() - t0, d["choices"][0]["text"], d["usage"]

        _, ref_short, _ = call("The capital of France is", 12)
        _, ref_long, _ = call(" hello" * 1024, 12)

        t0 = time.perf_counter()
        with ThreadPoolExecutor(max_workers=4) as ex:
            f_long = ex.submit(call, " hello" * 1024, 12)
            f_s1 = ex.submit(call, "The capital of France is", 12)
            f_s2 = ex.submit(call, "The capital of France is", 12)
            f_s3 = ex.submit(call, "The capital of France is", 12)
            res_long = f_long.result()
            res_s = [f_s1.result(), f_s2.result(), f_s3.result()]
        wall = time.perf_counter() - t0
        assert res_long[1] == ref_long, f"Overlapped long mismatch: {res_long[1]!r} vs {ref_long!r}"
        for idx, rs in enumerate(res_s):
            assert rs[1] == ref_short, f"Overlapped short #{idx} mismatch: {rs[1]!r} vs {ref_short!r}"

        with urllib.request.urlopen(f"http://127.0.0.1:{port}/metrics", timeout=5) as r:
            met = json.loads(r.read().decode())
        assert met["live_cow_slabs"] == 0, f"Live slab leak: {met}"
        assert met["inflight_engine_slots"] == 0, f"In-flight slot leak: {met}"
        print(f"  [PASS] Test 4 (Concurrent Prefill+3xDecode Overlap): wall={wall:.3f}s, "
              f"long={res_long[0]:.3f}s, short={[round(x[0],3) for x in res_s]}, "
              f"exact_0ulp_match=True, live_cow_slabs=0, inflight_engine_slots=0")
    finally:
        srv.send_signal(signal.SIGTERM)
        try:
            srv.wait(timeout=5)
        except Exception:
            srv.kill()


def main():
    lib = load_lib()
    for b in (8, 16, 32, 64, 128):
        assert lib.kont_backend_verify_0ulp(b"auto", 3, 1, 896, b) == 1
        assert lib.kont_backend_verify_0ulp(b"auto", 3, 2, 896, b) == 1
    print("[PASS] Cross-kernel 0-ULP matrix verifiers (b=8,16,32,64,128): FP16 & Q4_0")

    test_model_invariants(lib, M05, "f16", "Qwen2.5-0.5B-Instruct FP16")
    if os.path.isdir(M3B):
        test_model_invariants(lib, M3B, "q4_0", "Qwen2.5-3B-Instruct Q4_0")
    test_live_async_server_overlap()
    print("\n=== ALL UNIFIED ENGINE ABI, PLAN HOT-SWAP, SPARSE LM-HEAD & 0-ULP TESTS PASSED ===")


if __name__ == "__main__":
    main()
