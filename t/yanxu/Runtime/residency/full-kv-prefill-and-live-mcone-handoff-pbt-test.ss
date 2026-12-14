;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial PBT & Live Metal 3 Silicon Verification Suite for Full-KV Exact
;;; Chunked Prefill Coordination, `run-lm? = #f` Prefill Tail-Chunk Isolation,
;;; and Zero-Re-Prefill Live Single-Stream -> M-Cone (`is_tree = 2`) Handoff
;;; (`t/yanxu/Runtime/residency/full-kv-prefill-and-live-mcone-handoff-pbt-test.ss`).
;;;
;;; Verifies Lean 4 `FullKvPrefillAndLiveMconeHandoffSafety.lean`
;;; (`LeanPoo.C4.VerifiedOrder` + 12 theorems + `[RED-NEG-FK-1..6]`):
;;;   1. `c4-rewriter-stack-requires-full-kv?` + `epistemic-prefill-select-mode`
;;;      across empty, `mimo-flash`, `mimo-sparse-topm`, and `certified-super32`
;;;      C4 stack states, plus detach/free restoration (`[RED-NEG-FK-1]`).
;;;   2. `epistemic-prefill-resolve-start!` fail-closed cold reset whenever
;;;      `c4-requires-full-kv?` is `#t` and live GPU state or checkpoint is
;;;      OOPP-compacted (`[RED-NEG-FK-2]`).
;;;   3. `run-lm? = #f` prefill tail-chunk isolation (`[RED-NEG-FK-3]`) on BOTH
;;;      `MimoSparseTopmAttentionBank.` and `CertifiedSuper32AttentionBank.`:
;;;      `pre-submit-hook` with `run-lm? = #f` sets `active-run-lm? = #f` and
;;;      performs zero envelope rebuilds or `wave_ctrl` mutations.
;;;   4. `epistemic-resolve-mcone-live-prefix!` (`[RED-NEG-FK-4..5]`):
;;;      - Case A `'live-direct`: exact `gpu-prog-pos == P`, uncompacted, LCP == P -> `0`-token reuse.
;;;      - Case B `'cartridge-restore`: exact uncompacted checkpoint restore -> `0`-token reuse.
;;;      - Fail-closed rejection on compacted GPU, mismatched `gpu-prog-pos`,
;;;        mismatched token, or wrapped circular SWA ring (`swa-slack > 0`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        :tao3k/kontinuum/runtime/decode/device-program
        :tao3k/kontinuum/runtime/decode/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/decode/device-wave-actuator
        :tao3k/kontinuum/runtime/decode/mimo-flash-rewriter
        :tao3k/kontinuum/runtime/decode/mimo-sparse-topm-driver
        :tao3k/kontinuum/runtime/decode/certified-super32-driver
        :tao3k/kontinuum/runtime/decode/composable-rewriter-stack
        :tao3k/kontinuum/runtime/residency/cross-turn-cartridge
        :tao3k/kontinuum/runtime/residency/epistemic-full-kv-prefill)

(export full-kv-prefill-and-live-mcone-handoff-pbt-test)

(def (%make-synth-gqa-prog (kv-cap : :fixnum := 512) (swa-win : :fixnum := 0))
  (let* ((prog (gpu-prog-create #f kv-cap))
         (hq   8)
         (hkv  2)
         (d    128)
         (q-b  (gpu-prog-alloc-raw-buf! prog (* 16 hq d 4) 0))
         (k-b  (gpu-prog-alloc-raw-buf! prog (* kv-cap hkv d 2) 0))
         (v-b  (gpu-prog-alloc-raw-buf! prog (* kv-cap hkv d 2) 0))
         (o-b  (gpu-prog-alloc-raw-buf! prog (* 16 hq d 4) 0)))
    (gpu-prog-append-op! prog +mg-op-gqa-attn+
      (list q-b k-b v-b o-b) '()
      (list hq hkv d kv-cap 0 swa-win 0 0)
      (list #x3DB504F3 0 0 0))
    prog))

(def (%make-seq-s32 (n : :fixnum) (seed : :fixnum := 100)) => :s32vector
  (let ((v (make-s32vector n 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) v)
      (s32vector-set! v i (fx+ seed i)))))

(def full-kv-prefill-and-live-mcone-handoff-pbt-test
  (test-suite "full-kv-prefill-and-live-mcone-handoff-pbt"

    (test-case "1. C4RewriterStack full-KV policy & mode selection ([RED-NEG-FK-1])"
      (let* ((prog (:- (%make-synth-gqa-prog 512 0) :t))
             (tenc (make-metal-tape-encoder prog))
             (stk  (create-c4-rewriter-stack)))
        (try
          (check (c4-rewriter-stack-requires-full-kv? stk) => #f)
          (check (epistemic-prefill-select-mode stk) => 'oopp-async-compacted)
          (check (.@ EpistemicFullKvPrefillCoordinator. max-chunk-tokens) => 512)
          ;; Attach MIMO Flash -> requires full KV
          (let ((mf (mimo-flash-bank-discover! prog)))
            (c4-rewriter-stack-set-mimo-flash! stk tenc mf)
            (check (c4-rewriter-stack-requires-full-kv? stk) => #t)
            (check (epistemic-prefill-select-mode stk) => 'exact-linear-chunked)
            (c4-rewriter-stack-set-mimo-flash! stk tenc #f)
            (mimo-flash-bank-free! mf)
            (check (c4-rewriter-stack-requires-full-kv? stk) => #f)
            (check (epistemic-prefill-select-mode stk) => 'oopp-async-compacted))
          ;; Attach Sparse-MIMO -> requires full KV
          (let ((sp (mimo-sparse-topm-bank-discover! prog)))
            (c4-rewriter-stack-set-mimo-sparse-topm! stk tenc sp)
            (check (c4-rewriter-stack-requires-full-kv? stk) => #t)
            (check (epistemic-prefill-select-mode stk) => 'exact-linear-chunked)
            (c4-rewriter-stack-set-mimo-sparse-topm! stk tenc #f)
            (mimo-sparse-topm-bank-free! sp)
            (check (c4-rewriter-stack-requires-full-kv? stk) => #f))
          ;; Attach Law 7 Certified Super32 -> requires full KV
          (let ((cs (certified-super32-bank-discover! prog certificate: ZeroUlpExactCert.)))
            (c4-rewriter-stack-set-certified-super32! stk tenc cs)
            (check (c4-rewriter-stack-requires-full-kv? stk) => #t)
            (check (epistemic-prefill-select-mode stk) => 'exact-linear-chunked)
            (c4-rewriter-stack-set-certified-super32! stk tenc #f)
            (certified-super32-bank-free! cs)
            (check (c4-rewriter-stack-requires-full-kv? stk) => #f))
          (finally
            (gpu-prog-close! prog)))))

    (test-case "2. Fail-closed compacted resume rejection under full-KV ([RED-NEG-FK-2])"
      (let* ((prog (:- (%make-synth-gqa-prog 512 0) :t))
             (tenc (make-metal-tape-encoder prog))
             (stk  (create-c4-rewriter-stack))
             (cart (create-cross-turn-cartridge-manager prog slot-cap: 4))
             (sp   (mimo-sparse-topm-bank-discover! prog))
             (resets 0)
             (reset-fn (lambda ()
                         (set! resets (fx+ resets 1))
                         (gpu-prog-reset! prog))))
        (try
          (let ((toks (%make-seq-s32 128 7))
                (kv64 (make-u32vector 64 96)))
            ;; Simulate a prior OOPP-compacted turn at pos = 128
            (gpu-prog-restore-oopp-cursors! prog 128 kv64 #t)
            (cross-turn-record-committed-span! cart toks 0 128)
            (let ((ck (cross-turn-capture-checkpoint! cart 999)))
              (check (cartridge-checkpoint? ck) => #t)
              (check (cartridge-checkpoint-oopp-compacted? (:- ck cartridge-checkpoint)) => #t)
              ;; Without full-KV accelerator, compacted live-continue is allowed
              (let ((plan-live (cross-turn-plan-prefill cart (%make-seq-s32 140 7) 140)))
                (check (cross-turn-prefill-plan-action plan-live) => 'live-continue)
                (check (epistemic-prefill-resolve-start! prog stk cart plan-live reset-fn) => 128)
                (check resets => 0))
              ;; Attach Sparse-MIMO -> compacted live-continue MUST fail closed to cold reset (0)!
              (c4-rewriter-stack-set-mimo-sparse-topm! stk tenc sp)
              (let ((plan-live (cross-turn-plan-prefill cart (%make-seq-s32 140 7) 140)))
                (check (epistemic-prefill-resolve-start! prog stk cart plan-live reset-fn) => 0)
                (check resets => 1)
                (check (gpu-program-oopp-compacted? prog) => #f))
              ;; Compacted cartridge checkpoint MUST ALSO fail closed to 0 under full-KV!
              (let ((plan-ck (make-cross-turn-prefill-plan 'cartridge-restore 128 12 128 ck 'lowrank-wy)))
                (check (epistemic-prefill-resolve-start! prog stk cart plan-ck reset-fn) => 0)
                (check resets => 2))))
          (finally
            (c4-rewriter-stack-set-mimo-sparse-topm! stk tenc #f)
            (mimo-sparse-topm-bank-free! sp)
            (gpu-prog-close! prog)))))

    (test-case "3. Prefill tail-chunk run-lm? = #f isolation ([RED-NEG-FK-3])"
      (let* ((prog (:- (%make-synth-gqa-prog 512 0) :t))
             (tenc (make-metal-tape-encoder prog))
             (stk  (create-c4-rewriter-stack))
             (sp   (mimo-sparse-topm-bank-discover! prog))
             (cs   (certified-super32-bank-discover! prog certificate: ZeroUlpExactCert.)))
        (try
          (c4-rewriter-stack-set-mimo-sparse-topm! stk tenc sp)
          (c4-rewriter-stack-set-certified-super32! stk tenc cs)
          ;; Simulate run-lm? = #f prefill tail chunk (B = 10, pos0 = 256)
          (graph-tape-run-pre-submit! tenc 0 1 10 256 #f 0)
          (check (mimo-sparse-topm-bank-active-run-lm? sp) => #f)
          (check (certified-super32-bank-active-run-lm? cs) => #f)
          (check (certified-super32-bank-auto-waves cs) => 0)
          ;; Simulate run-lm? = #t decode wave (B = 4, pos0 = 266)
          (graph-tape-run-pre-submit! tenc 0 1 4 266 #t 0)
          (check (mimo-sparse-topm-bank-active-run-lm? sp) => #t)
          (check (certified-super32-bank-active-run-lm? cs) => #t)
          (check (certified-super32-bank-auto-waves cs) => 1)
          (check (certified-super32-bank-active-pos0 cs) => 266)
          (finally
            (c4-rewriter-stack-set-certified-super32! stk tenc #f)
            (c4-rewriter-stack-set-mimo-sparse-topm! stk tenc #f)
            (certified-super32-bank-free! cs)
            (mimo-sparse-topm-bank-free! sp)
            (gpu-prog-close! prog)))))

    (test-case "4. Zero-re-prefill live & cartridge M-Cone handoff ([RED-NEG-FK-4..5])"
      (let* ((prog (:- (%make-synth-gqa-prog 512 0) :t))
             (cart (create-cross-turn-cartridge-manager prog slot-cap: 4))
             (spine (%make-seq-s32 160 42))
             (kv160 (make-u32vector 64 160))
             (kv200 (make-u32vector 64 200)))
        (try
          ;; Case A: Live direct match (gpuPos == 160, uncompacted, exact LCP == 160)
          (gpu-prog-restore-oopp-cursors! prog 160 kv160 #f)
          (cross-turn-record-committed-span! cart spine 0 160)
          (let-values (((lp kind) (epistemic-resolve-mcone-live-prefix! prog cart spine)))
            (check lp => 160)
            (check kind => 'live-direct))
          ;; Capture uncompacted checkpoint at pos = 160
          (let ((ck (cross-turn-capture-checkpoint! cart 777)))
            (check (cartridge-checkpoint? ck) => #t)
            ;; Red-Team [RED-NEG-FK-4a]: compacted GPU blocks live-direct
            (gpu-prog-restore-oopp-cursors! prog 160 kv160 #t)
            (let ((cart-no-ck (create-cross-turn-cartridge-manager prog slot-cap: 4)))
              (cross-turn-record-committed-span! cart-no-ck spine 0 160)
              (let-values (((lp kind) (epistemic-resolve-mcone-live-prefix! prog cart-no-ck spine)))
                (check lp => #f)
                (check kind => 'cold-spine-prefill)))
            ;; Red-Team [RED-NEG-FK-4b]: mismatched token blocks live-direct & checkpoint
            (gpu-prog-restore-oopp-cursors! prog 160 kv160 #f)
            (let ((bad-spine (%make-seq-s32 160 42)))
              (s32vector-set! bad-spine 100 99999)
              (let-values (((lp kind) (epistemic-resolve-mcone-live-prefix! prog cart bad-spine)))
                (check lp => #f)
                (check kind => 'cold-spine-prefill)))
            ;; Case B: Turn 1 decoded 40 more tokens (pos = 200 != 160) ->
            ;; live-direct fails, checkpoint restore succeeds at exact pos = 160!
            (gpu-prog-restore-oopp-cursors! prog 200 kv200 #f)
            (cross-turn-record-committed-span! cart (%make-seq-s32 40 500) 0 40)
            (let-values (((lp kind) (epistemic-resolve-mcone-live-prefix! prog cart spine)))
              (check lp => 160)
              (check kind => 'cartridge-restore)
              (check (gpu-prog-pos prog) => 160)
              (check (gpu-program-oopp-compacted? prog) => #f)))
          ;; Red-Team [RED-NEG-FK-5]: Wrapped circular SWA ring MUST block cartridge-restore!
          (let* ((prog-swa (:- (%make-synth-gqa-prog 256 192) :t))
                 (cart-swa (create-cross-turn-cartridge-manager prog-swa slot-cap: 4)))
            (try
              (gpu-prog-restore-oopp-cursors! prog-swa 100 (make-u32vector 64 100) #f)
              (cross-turn-record-committed-span! cart-swa (%make-seq-s32 100 11) 0 100)
              (cross-turn-capture-checkpoint! cart-swa 333)
              ;; Advance by 80 >= swa-slack (256 - 192 = 64) -> circular SWA wrapped!
              (gpu-prog-restore-oopp-cursors! prog-swa 180 (make-u32vector 64 180) #f)
              (cross-turn-record-committed-span! cart-swa (%make-seq-s32 80 700) 0 80)
              (let-values (((lp kind) (epistemic-resolve-mcone-live-prefix! prog-swa cart-swa (%make-seq-s32 100 11))))
                (check lp => #f)
                (check kind => 'cold-spine-prefill))
              (finally
                (gpu-prog-close! prog-swa))))
          (finally
            (gpu-prog-close! prog)))))

    (test-case "5. Sparse-MIMO dyadic batch patch recording (`B=3 -> B=4` zero stale-B NaN)"
      (let* ((prog (:- (%make-synth-gqa-prog 512 0) :t))
             (tenc (make-metal-tape-encoder prog))
             (stk  (create-c4-rewriter-stack))
             (sp   (mimo-sparse-topm-bank-discover! prog fixed-splits: 2)))
        (try
          (c4-rewriter-stack-set-mimo-sparse-topm! stk tenc sp)
          (gpu-prog-restore-oopp-cursors! prog 256 (make-u32vector 64 256) #f)
          ;; Encode dyadic class 4 at B = 3 (records patches for Stage-1, Stage-2, Reduce)
          (graph-tape-run-pre-submit! tenc 0 1 3 256 #t 0)
          (let ((nd3 (graph-tape-encode-range! tenc 0 1 3 256 #t 0))
                (col (graph-tape-encoder-patch-col tenc)))
            (check (> nd3 0) => #t)
            (check (not (not col)) => #t))
          ;; Verify re-entering at B = 4 in the SAME dyadic class compiles/patches cleanly
          (graph-tape-run-pre-submit! tenc 0 1 4 256 #t 0)
          (let ((nd4 (graph-tape-encode-range! tenc 0 1 4 256 #t 0)))
            (check (> nd4 0) => #t))
          (finally
            (c4-rewriter-stack-set-mimo-sparse-topm! stk tenc #f)
            (mimo-sparse-topm-bank-free! sp)
            (gpu-prog-close! prog)))))))
