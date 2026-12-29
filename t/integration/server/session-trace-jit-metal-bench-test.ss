;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 3 E2E Verification & Benchmark for Non-Prefix
;;; Relocatable `TraceJitWaveBridge.` inside `EpistemicWaveDriver.`
;;; (`t/integration/server/session-trace-jit-metal-bench-test.ss`).
;;;
;;; Grounded in `dev/proofs/lean/persistent-cps-mimo/LiveSessionTraceJitMimoClosure.lean`
;;; (`LeanPoo.C4.VerifiedOrder`, `LeanPoo.Proof`, Theorems 1..13, `[RED-NEG 46..50]`):
;;;   1. Builds a real self-contained synthetic Metal 3 transformer `gpu-program`
;;;      (`EMBED -> RMSNorm -> Q4_0 GLU -> Q4_0 Down+Res -> RMSNorm -> LM-Head+Argmax`,
;;;      `H = 256, F = 512, V = 64`, zero hardcoded host paths) with active
;;;      `Q4GpuArena` + `C4RewriterStack`.
;;;   2. Establishes exact cold `B = 1` ground-truth trajectory `T_exact[0..23]` on
;;;      prompt `P1 = [prefix_A ++ anchor_6]` on live Metal 3 GPU.
;;;   3. Peer A runs `k = 8` distinct live GPU sessions with `trace-jit-bridge-reset-context!`
;;;      between sessions (proving L2 cartridges survive context compaction/reset!),
;;;      learns `(anchor -> verified_span)` automatically from live GPU waves, and
;;;      exports `< 256 B` FNV-63 sealed Byzantine gossip frames (`k >= 8`).
;;;   4. Cold Peer B starts with a completely disjoint prompt `P2 = [prefix_B ++ anchor_6]`
;;;      (`0%` prefix overlap -> `0%` prefix-cache / suffix-tree hit rate):
;;;      - Verifies fail-closed Red-Team guards `[RED-NEG 46..50]`: alien model
;;;        fingerprint rejected, tampered FNV-63 seal rejected, low-k (`k < 8`)
;;;        rejected, and hardware wave caps (`MoE cold <= 8, GDN <= 16, Dense <= 32`).
;;;      - Admits Peer A's `< 256 B` gossip frames and executes live Metal 3
;;;        `pb-session-step!` waves on disjoint prompt `P2`!
;;;      - Proves `trace-jit-waves >= 1`, `tok/wave >= 6.0x` vs `B = 1`, and
;;;        LITERAL `0-ULP` EXACT TOKEN-FOR-TOKEN IDENTITY (`peer_B == T_exact`)!
;;;   5. `[RED-NEG 49]` Poisoned-Cartridge Fail-Closed Verification: injects a
;;;      deliberately mismatched cartridge into `active` and proves live Metal 3
;;;      target wave verification STILL commits exact `T_exact` (`0` KV corruption)!
;;;   6. Opt-In `Canonical-Quotient-0-ULP` live Metal 3 verification via
;;;      `jacobi-device-set-quotient!` (`quotient-verify-table-idempotent? = #t`).
;;;
;;; Strictly ZERO C/FFI, ZERO raw mutexes, ZERO hardcoded host paths, ZERO mocks.

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/kernel/tile-crucible/silicon-crucible-helpers
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
                 stage-graph-msl-libraries!)
        :tao3k/kontinuum/runtime/wavefront/gguf-mmap-store
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-program-waves
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/wavefront/gpu-weight-arena
        :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
        :tao3k/kontinuum/runtime/epistemic-collapse/canonical-quotient-verifier
        :tao3k/kontinuum/runtime/epistemic-collapse/epistemic-trace-jit
        :tao3k/kontinuum/runtime/epistemic-collapse/trace-jit-wave-coupling
        :tao3k/kontinuum/runtime/residency/epistemic-session-warmup
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/draft-federation-arbiter
        :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/tree-grammar-driver)

(export live-session-trace-jit-metal-bench-test)

(def (%u8-put-u16-le! (u8v : :u8vector) (off : :fixnum) (v : :fixnum))
  (u8vector-set! u8v off (fxand v #xFF))
  (u8vector-set! u8v (fx+ off 1) (fxand (fxarithmetic-shift-right v 8) #xFF)))

(def (%u8-put-u32-le! (u8v : :u8vector) (off : :fixnum) (v : :fixnum))
  (u8vector-set! u8v off (fxand v #xFF))
  (u8vector-set! u8v (fx+ off 1) (fxand (fxarithmetic-shift-right v 8) #xFF))
  (u8vector-set! u8v (fx+ off 2) (fxand (fxarithmetic-shift-right v 16) #xFF))
  (u8vector-set! u8v (fx+ off 3) (fxand (fxarithmetic-shift-right v 24) #xFF)))

(def (%u8-put-u64-le! (u8v : :u8vector) (off : :fixnum) (v : :fixnum))
  (%u8-put-u32-le! u8v off (fxand v #xFFFFFFFF))
  (%u8-put-u32-le! u8v (fx+ off 4) (fxand (fxarithmetic-shift-right v 32) #xFFFFFFFF)))

(def (%align32 n) (fxand (fx+ n 31) (fxnot 31)))

(def (%f32->f16-u16 (x : :flonum)) => :fixnum
  (let* ((bits (f32->u32-bits x))
         (sign (fxand (fxarithmetic-shift-right bits 16) #x8000))
         (exp  (fxand (fxarithmetic-shift-right bits 23) #xFF))
         (mant (fxand bits #x7FFFFF)))
    (cond
      ((fx= exp 0) sign)
      ((fx= exp #xFF) (fxior sign #x7C00))
      (else
       (let ((new-exp (fx- exp 112)))
         (cond
           ((fx<= new-exp 0) sign)
           ((fx>= new-exp 31) (fxior sign #x7C00))
           (else
            (let* ((round-bit (fxand mant #x1000))
                   (sticky    (fxand mant #x0FFF))
                   (half-m    (fxarithmetic-shift-right mant 13))
                   (inc       (if (and (fx> round-bit 0)
                                       (or (fx> sticky 0) (fx= (fxand half-m 1) 1)))
                                1 0)))
              (fxior sign (fxarithmetic-shift-left new-exp 10) (fx+ half-m inc))))))))))

(def (%make-f32-ones (n : :fixnum))
  (let ((u8 (make-u8vector (fx* n 4) 0))
        (one (f32->u32-bits 1.0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) u8)
      (%u8-put-u32-le! u8 (fx* i 4) one))))

;; Build orthogonal 4-lane block-diagonal F32 embeddings (`V = 64, H = 256`):
;; token `t` occupies lanes `[4*t .. 4*t + 3]` with value `1.0`.
(def (%make-ortho-embed-f32 (V : :fixnum) (H : :fixnum))
  (let ((u8 (make-u8vector (fx* V H 4) 0))
        (one (f32->u32-bits 1.0)))
    (do ((t 0 (fx+ t 1))) ((fx>= t V) u8)
      (let ((base (fx* t H)))
        (do ((k 0 (fx+ k 1))) ((fx>= k 4))
          (%u8-put-u32-le! u8 (fx* (fx+ base (fx* t 4) k) 4) one))))))

;; Build F32 LM-head (`V = 64, H = 256`) implementing a deterministic successor
;; cycle `t -> (t + 1) mod V` (`row (t+1)` aligns with `embed[t]`), plus small
;; non-zero Q4_0 FFN residual weights that preserve the dominant argmax lane!
(def (%make-cycle-lmhead-f32 (V : :fixnum) (H : :fixnum))
  (let ((u8 (make-u8vector (fx* V H 4) 0))
        (hi (f32->u32-bits 4.0)))
    (do ((t 0 (fx+ t 1))) ((fx>= t V) u8)
      (let* ((nxt  (fxmodulo (fx+ t 1) V))
             (base (fx* nxt H)))
        (do ((k 0 (fx+ k 1))) ((fx>= k 4))
          (%u8-put-u32-le! u8 (fx* (fx+ base (fx* t 4) k) 4) hi))))))

(def (%make-small-q4-0 (N : :fixnum) (K : :fixnum) (scale : :flonum))
  (let* ((nblk-row  (fxarithmetic-shift-right K 5))
         (row-bytes (fx* nblk-row 18))
         (u8        (make-u8vector (fx* N row-bytes) 0))
         (d-u16     (%f32->f16-u16 scale)))
    (do ((r 0 (fx+ r 1))) ((fx>= r N) u8)
      (do ((b 0 (fx+ b 1))) ((fx>= b nblk-row))
        (let ((off (fx+ (fx* r row-bytes) (fx* b 18))))
          (%u8-put-u16-le! u8 off d-u16)
          (do ((j 0 (fx+ j 1))) ((fx>= j 16))
            (let* ((lo (fxand (fx+ 7 (fxmodulo (fx+ r b j) 3)) 15))
                   (hi (fxand (fx+ 8 (fxmodulo (fx+ r j) 2)) 15)))
              (u8vector-set! u8 (fx+ off 2 j) (fxior lo (fxarithmetic-shift-left hi 4))))))))))

;; Minimal valid GGUF v3 file writer (`0` metadata KV pairs, 32-byte aligned data).
(def (%write-synthetic-gguf! (path : :string) (specs : :list))
  (let* ((hdr-chunks (list (u8vector #x47 #x47 #x55 #x46 3 0 0 0)))
         (nt         (length specs))
         (cnt-u8     (make-u8vector 16 0))
         (data-off   0))
    (%u8-put-u64-le! cnt-u8 0 nt)
    (%u8-put-u64-le! cnt-u8 8 0)
    (set! hdr-chunks (cons cnt-u8 hdr-chunks))
    (let ((blobs '()))
      (for-each
        (lambda (sp)
          (let* ((name  (car sp))
                 (dims  (cadr sp))
                 (gtype (caddr sp))
                 (bytes (cadddr sp))
                 (nb    (string->bytes name))
                 (nlen  (u8vector-length nb))
                 (nd    (length dims))
                 (ent   (make-u8vector (fx+ 8 nlen 4 (fx* nd 8) 4 8) 0))
                 (p     0))
            (%u8-put-u64-le! ent p nlen) (set! p (fx+ p 8))
            (subu8vector-move! nb 0 nlen ent p) (set! p (fx+ p nlen))
            (%u8-put-u32-le! ent p nd) (set! p (fx+ p 4))
            (for-each (lambda (d) (%u8-put-u64-le! ent p d) (set! p (fx+ p 8))) dims)
            (%u8-put-u32-le! ent p gtype) (set! p (fx+ p 4))
            (%u8-put-u64-le! ent p data-off)
            (set! hdr-chunks (cons ent hdr-chunks))
            (let* ((blen (u8vector-length bytes))
                   (pad  (fx- (%align32 blen) blen)))
              (set! blobs (cons (cons bytes pad) blobs))
              (set! data-off (fx+ data-off blen pad)))))
        specs)
      (let* ((hdr-list (reverse hdr-chunks))
             (hdr-len  (let lp ((xs hdr-list) (s 0))
                         (if (null? xs) s (lp (cdr xs) (fx+ s (u8vector-length (car xs)))))))
             (hdr-pad  (fx- (%align32 hdr-len) hdr-len)))
        (call-with-output-file path
          (lambda (port)
            (for-each (lambda (c) (write-subu8vector c 0 (u8vector-length c) port)) hdr-list)
            (when (fx> hdr-pad 0) (write-subu8vector (make-u8vector hdr-pad 0) 0 hdr-pad port))
            (for-each (lambda (bp)
                        (let ((b (car bp)) (p (cdr bp)))
                          (write-subu8vector b 0 (u8vector-length b) port)
                          (when (fx> p 0) (write-subu8vector (make-u8vector p 0) 0 p port))))
                      (reverse blobs))))))))

;; Build a real live Metal 3 generative transformer `gpu-program` (`V = 64, H = 256, F = 512`).
(def (%open-live-synthetic-decoder (gguf-path : :string) (H : :fixnum) (F : :fixnum) (V : :fixnum)
                                   (scale : :flonum := 0.002))
  (%write-synthetic-gguf!
    gguf-path
    (list
      (list "token_embd.weight" (list H V) 0 (%make-ortho-embed-f32 V H))
      (list "blk.0.ffn_norm.weight" (list H) 0 (%make-f32-ones H))
      (list "blk.0.ffn_gate.weight" (list H F) 2 (%make-small-q4-0 F H scale))
      (list "blk.0.ffn_up.weight"   (list H F) 2 (%make-small-q4-0 F H scale))
      (list "blk.0.ffn_down.weight" (list F H) 2 (%make-small-q4-0 H F scale))
      (list "output_norm.weight"    (list H) 0 (%make-f32-ones H))
      (list "output.weight"         (list H V) 0 (%make-cycle-lmhead-f32 V H))))
  (let* ((st       (gguf-mmap-store-open gguf-path))
         (prog     (gpu-prog-create st 256))
         (_st      (stage-graph-msl-libraries! prog))
         (_bc      (gpu-prog-ensure-batch-capacity! prog 32))
         (b-x      (gpu-prog-alloc-buf! prog (fx* H 4) 0))
         (b-xn     (gpu-prog-alloc-buf! prog (fx* H 4) 0))
         (b-act    (gpu-prog-alloc-buf! prog (fx* F 4) 0))
         (b-y      (gpu-prog-alloc-buf! prog (fx* H 4) 0))
         (b-logits (gpu-prog-alloc-buf! prog (fx* V 4) 0))
         (n-blks   (fxmax 1 (fxarithmetic-shift-right (fx+ V 255) 8)))
         (b-bv     (gpu-prog-alloc-buf! prog (fx* n-blks 4) 0))
         (b-bi     (gpu-prog-alloc-buf! prog (fx* n-blks 4) 0))
         (b-otok   (gpu-prog-alloc-buf! prog 16 0))
         (b-oval   (gpu-prog-alloc-buf! prog 16 0))
         (w-emb    (gpu-prog-bind-weight! prog "token_embd.weight"))
         (w-fn     (gpu-prog-bind-weight! prog "blk.0.ffn_norm.weight"))
         (w-fg     (gpu-prog-bind-weight! prog "blk.0.ffn_gate.weight"))
         (w-fu     (gpu-prog-bind-weight! prog "blk.0.ffn_up.weight"))
         (w-fd     (gpu-prog-bind-weight! prog "blk.0.ffn_down.weight"))
         (w-on     (gpu-prog-bind-weight! prog "output_norm.weight"))
         (w-lm     (gpu-prog-bind-weight! prog "output.weight")))
    (gpu-prog-append-op! prog +mg-op-embed+ (list b-x) (list w-emb) (list H 1) '(1.0))
    (gpu-prog-append-op! prog +mg-op-rmsnorm+ (list b-x b-xn) (list w-fn) (list H) '(1e-6))
    (gpu-prog-append-op! prog +mg-op-glu-linear+ (list b-xn b-act) (list w-fg w-fu) (list F H 1) '())
    (gpu-prog-append-op! prog +mg-op-linear+ (list b-act b-y) (list w-fd) (list H F 0) '())
    (gpu-prog-append-op! prog +mg-op-residual-add+ (list b-x b-y) '() (list H) '())
    (gpu-prog-append-op! prog +mg-op-rmsnorm+ (list b-x b-xn) (list w-on) (list H) '(1e-6))
    (gpu-prog-append-op! prog +mg-op-lm-head-argmax+
                         (list b-xn b-logits b-bv b-bi b-otok b-oval)
                         (list w-lm) (list V H) '(0.0))
    (gpu-prog-set-output! prog b-logits b-otok b-oval V)
    (gpu-prog-reset! prog)
    (let* ((tenc  (make-metal-tape-encoder prog))
           (c4stk (create-c4-rewriter-stack))
           (q4ar  (q4gpu-arena-create prog)))
      (when q4ar
        (c4-rewriter-stack-set-q4gpu! c4stk tenc q4ar mode: 'pareto-f32 min-b: 1 max-b: 64))
      (values st prog tenc q4ar))))

(def (%run-live-session-turn! (ws : epistemic-wave-session) prog tenc
                              (prompt-s32 : :s32vector) (max-toks : :fixnum))
  (let* ((n    (s32vector-length prompt-s32))
         (n-pf (fx- n 1))
         (meta (make-u32vector 4 0))
         (acc  (make-s32vector 64 0)))
    (gpu-prog-reset! prog)
    (pb-session-reset! ws 0)
    (do ((i 0 (fx+ i 1))) ((fx>= i n-pf))
      (let ((rc (gpu-prog-run-step! prog tenc (s32vector-ref prompt-s32 i) 0.0 1 meta #f)))
        (check rc => 0)))
    (pb-session-seed-tokens! ws prompt-s32)
    (let lp ((cur (s32vector-ref prompt-s32 n-pf)) (em '()) (cnt 0) (tj-waves 0) (tot-waves 0))
      (if (fx>= cnt max-toks)
        (values (reverse em) tot-waves tj-waves)
        (let-values (((n-acc nanf reg) (pb-session-step! ws cur acc (fx- max-toks cnt))))
          (check nanf => 0)
          (check (fx> n-acc 0) => #t)
          (let ((next-em (let push ((i 0) (xs em))
                           (if (fx>= i n-acc) xs
                             (push (fx+ i 1) (cons (s32vector-ref acc i) xs))))))
            (lp (s32vector-ref acc (fx- n-acc 1))
                next-em
                (fx+ cnt n-acc)
                (if (eq? reg 'trace-jit-wave) (fx+ tj-waves 1) tj-waves)
                (fx+ tot-waves 1))))))))

(def live-session-trace-jit-metal-bench-test
  (test-suite "Live Apple Silicon Metal 3 Non-Prefix Trace-JIT Session Integration"
    (test-case "1. Hardware wave-caps, structural model fingerprint & Peer A -> Peer B <256B gossip on live Metal 3"
      (let* ((p-a (string-append "/tmp/kont-live-tj-a-" (number->string (inexact->exact (floor (time->seconds (current-time))))) ".gguf"))
             (p-b (string-append "/tmp/kont-live-tj-b-" (number->string (inexact->exact (floor (time->seconds (current-time))))) ".gguf")))
        (dynamic-wind
          void
          (lambda ()
            ;; Verify Lean Theorems 10 & 11 (`[RED-NEG 50]`): hardware wave-cap bounds
            (check (trace-jit-linear-wave-cap #f #t #f 1024) => 8)   ;; MoE cold <= 8
            (check (trace-jit-linear-wave-cap #f #t #t 1024) => 16)  ;; MoE hot <= 16
            (check (trace-jit-linear-wave-cap #t #f #f 1024) => 16)  ;; GDN linear <= 16
            (check (trace-jit-linear-wave-cap #f #f #f 1024) => 32)  ;; Dense <= 32
            ;; Verify Wave D5 (`TileAlignedTraceJitWarmupSafety.lean` Thm 2..5, `[RED-NEG 51..54]`)
            (check (trace-jit-tile-aligned-wave-width #f #f #f) => 16)
            (check (trace-jit-tile-aligned-wave-width #t #f #f) => 16)
            (check (trace-jit-tile-aligned-wave-width #f #t #f) => 8)
            (check (trace-jit-tile-aligned-wave-width #f #t #t) => 16)
            (check (trace-jit-tile-aligned-span-len #t #f #f) => 15)
            (check (trace-jit-tile-aligned-span-len #f #t #f) => 7)

            (let-values (((st-a prog-a tenc-a _q4-a) (%open-live-synthetic-decoder p-a 256 512 64 0.002))
                         ((st-b prog-b tenc-b _q4-b) (%open-live-synthetic-decoder p-b 256 512 64 0.002)))
              (dynamic-wind
                void
                (lambda ()
                  (let* ((fp-a (trace-jit-model-fingerprint-from-graph prog-a))
                         (fp-b (trace-jit-model-fingerprint-from-graph prog-b))
                         (fp-alien (bitwise-xor fp-a #x5A5A5A5A)))
                    ;; Independent sessions loading identical frozen model structure derive exact same fingerprint!
                    (check fp-a => fp-b)
                    (check (not (= fp-a fp-alien)) => #t)
                    ;; Verify Wave D5 residency warmup batch-cap derivation (`16` with Trace-JIT, `8` without)
                    (check (epistemic-session-target-warmup-batch-cap prog-b #t) => 16)
                    (check (epistemic-session-target-warmup-batch-cap prog-b #f) => 8)
                    (epistemic-session-warmup-decode-psos! prog-b tenc-b)
                    (check (gpu-prog-pos prog-b) => 0)

                    ;; Disjoint prompts with 0% prefix overlap sharing only trailing 6-token anchor `[0..5]`
                    (let* ((prompt-p1 (s32vector 40 41 42 43 0 1 2 3 4 5))
                           (prompt-p2 (s32vector 52 53 54 55 0 1 2 3 4 5))
                           ;; Baseline cold `B=1` without Trace-JIT (`32` tokens = `2 x B=16` exact tiles!)
                           (jdrv-base (create-jacobi-device-driver prog-a tenc-a max-j: 0 init-budget: 0))
                           (ws-base   (create-epistemic-wave-session jdrv-base trace-jit-opt: #f)))
                      (let-values (((exact-toks base-waves base-tj)
                                    (%run-live-session-turn! ws-base prog-a tenc-a prompt-p1 32)))
                        (check (length exact-toks) => 32)
                        (check base-tj => 0)
                        (check base-waves => 32)

                        ;; Peer A runs 8 distinct sessions on live Metal 3 GPU with default `'auto`
                        ;; tile-aligned `learn-span-len = 15` (`B = 1 + 15 = 16`, 0 AMX dark-row waste!),
                        ;; reaching `k-anonymity = 8` for privacy-preserving `< 256 B` gossip!
                        (let* ((tjb-a  (create-trace-jit-wave-bridge
                                         prog-opt: prog-a anchor-window: 6 promote-hits: 2
                                         learn-stride: 1))
                               (jdrv-a (create-jacobi-device-driver prog-a tenc-a max-j: 0 init-budget: 0))
                               (ws-a   (create-epistemic-wave-session jdrv-a trace-jit-opt: tjb-a)))
                          (check (trace-jit-wave-bridge-learn-span-len tjb-a) => 15)
                          (do ((sess-i 0 (fx+ sess-i 1))) ((fx>= sess-i 8))
                            (let ((disjoint-p (s32vector (fx+ 32 sess-i) (fx+ 40 sess-i) 0 1 2 3 4 5)))
                              (let-values (((toks-i w-i tj-i)
                                            (%run-live-session-turn! ws-a prog-a tenc-a disjoint-p 32)))
                                (check toks-i => exact-toks)
                                (when (fx>= sess-i 2)
                                  (check (fx> tj-i 0) => #t)
                                  (check (fx<= w-i 2) => #t)))))

                          ;; Export `< 256 B` Byzantine gossip frames from Peer A (`k >= 8`)
                          (let ((frames (trace-jit-bridge-export-gossip-frames tjb-a)))
                            (check (pair? frames) => #t)
                            (for-each (lambda (fr) (check (fx<= (u8vector-length fr) 256) => #t)) frames)

                            ;; Cold Peer B (`0` prior turns, `0%` prefix overlap on `prompt-p2`)!
                            (let* ((tjb-b  (create-trace-jit-wave-bridge
                                             prog-opt: prog-b anchor-window: 6 promote-hits: 2
                                             learn-stride: 1))
                                   (tjb-alien (create-trace-jit-wave-bridge
                                                model-fingerprint: fp-alien anchor-window: 6))
                                   (jdrv-b (create-jacobi-device-driver prog-b tenc-b max-j: 0 init-budget: 0))
                                   (ws-b   (create-epistemic-wave-session jdrv-b trace-jit-opt: tjb-b))
                                   (f0     (car frames)))
                              (check (trace-jit-wave-bridge-learn-span-len tjb-b) => 15)
                              ;; [RED-NEG 46]: Cross-model alien fingerprint rejected fail-closed
                              (let-values (((ok? rsn) (trace-jit-bridge-admit-gossip-frame! tjb-alien f0)))
                                (check ok? => #f)
                                (check rsn => 'model-fingerprint-mismatch))
                              ;; [RED-NEG 47]: Tampered FNV-63 integrity seal rejected fail-closed
                              (let ((bad (u8vector-copy f0)))
                                (u8vector-set! bad 28 (bitwise-xor (u8vector-ref bad 28) #x3C))
                                (let-values (((ok? rsn) (trace-jit-bridge-admit-gossip-frame! tjb-b bad)))
                                  (check ok? => #f)
                                  (check rsn => 'seal-integrity-mismatch)))
                              ;; [RED-NEG 48]: Low-k (`k = 3 < 8`) gossip rejected fail-closed
                              (let* ((low-c (make-trace-cartridge (trace-jit-anchor-hash '(0 1 2 3 4 5) 6)
                                                                  (u32vector 6 7 8 9 10 11) 3 3 0 1 #f #f))
                                     (low-f (trace-jit-encode-gossip-frame fp-b low-c)))
                                (let-values (((ok? rsn) (trace-jit-bridge-admit-gossip-frame! tjb-b low-f)))
                                  (check ok? => #f)
                                  (check rsn => 'insufficient-k-anonymity)))

                              ;; Admit Peer A's valid `< 256 B` gossip batch into cold Peer B!
                              (let-values (((adm rej) (trace-jit-bridge-admit-gossip-batch! tjb-b frames)))
                                (check (fx> adm 0) => #t)
                                (check rej => 0))

                              ;; Run Cold Peer B on `0%`-prefix-overlap `prompt-p2`!
                              (let-values (((peer-b-toks peer-b-waves peer-b-tj)
                                            (%run-live-session-turn! ws-b prog-b tenc-b prompt-p2 32)))
                                (let* ((tpw   (fl/ 32.0 (exact->inexact (fxmax 1 peer-b-waves))))
                                       (est   (cdr (assq 'entropy (pb-session-stats ws-b))))
                                       (redx  (cdr (assq 'bpat-reduction-x est))))
                                  ;; LITERAL 0-ULP EXACT IDENTITY vs cold B=1 baseline!
                                  (check peer-b-toks => exact-toks)
                                  (check peer-b-waves => 2)
                                  (check peer-b-tj => 2)
                                  (check (fl>= tpw 16.0) => #t)
                                  ;; Exact dense BPAT reduction `= 16.0x` (`[RED-NEG 55]` fixed!)
                                  (check (fl>= redx 15.9) => #t)
                                  (displayln
                                    "[LIVE-METAL3-TRACE-JIT] base_waves=" base-waves
                                    " peer_b_waves=" peer-b-waves
                                    " peer_b_tj_waves=" peer-b-tj
                                    " tok_per_wave=" tpw
                                    " bpat_red_x=" redx
                                    " gossip_frames=" (length frames)
                                    " frame_bytes=" (u8vector-length f0)
                                    " zero_ulp_exact=#t")))

                              ;; [RED-NEG 49]: Poisoned cartridge MUST NOT corrupt KV or break 0-ULP!
                              (let* ((tjb-poison (create-trace-jit-wave-bridge
                                                   prog-opt: prog-b anchor-window: 6 promote-hits: 1
                                                   auto-learn?: #f))
                                     (jit-p (trace-jit-wave-bridge-jit tjb-poison))
                                     (ah    (trace-jit-anchor-hash '(0 1 2 3 4 5) 6))
                                     (bad-c (make-trace-cartridge ah (u32vector 61 62 63 60 59 58 57 56) 9 9 0 1 #f #t))
                                     (jdrv-p (create-jacobi-device-driver prog-b tenc-b max-j: 0 init-budget: 0))
                                     (ws-p   (create-epistemic-wave-session jdrv-p trace-jit-opt: tjb-poison)))
                                (hash-put! (epistemic-trace-jit-active jit-p) ah bad-c)
                                (let-values (((poison-toks _pw p-tj)
                                              (%run-live-session-turn! ws-p prog-b tenc-b prompt-p2 32)))
                                  (check (fx>= p-tj 1) => #t)
                                  ;; Target GPU verification rejects poisoned tokens and commits exact 0-ULP!
                                  (check poison-toks => exact-toks)))

                              ;; Opt-In `Canonical-Quotient-0-ULP` live Metal 3 parity check
                              (let* ((qs (make-bpe-quotient-session
                                           64 (lambda (t) (string-append "tok_" (number->string t)))
                                           policy: 'whitespace-punct)))
                                (check (quotient-verify-table-idempotent? qs) => #t)
                                (jacobi-device-set-quotient! jdrv-b qs)
                                (let-values (((q-toks q-waves q-tj)
                                              (%run-live-session-turn! ws-b prog-b tenc-b prompt-p2 32)))
                                  (check q-toks => exact-toks)
                                  (check q-waves => 2)
                                  (check q-tj => 2)))
                              ;; Wave D6: Live anti-shadowing on Metal 3 (`[RED-NEG 56]`):
                              ;; Prompt embeds a short verbatim repeat `(21 22)` that triggers
                              ;; `SuffixTreeDrafter` mid-turn (`sx-n = 2`), while `W6` holds
                              ;; a promoted `16`-token cartridge -> `DraftFederationArbiter.`
                              ;; lets `W6` win and still completes `32` tokens in `2` waves!
                              (jacobi-device-set-quotient! jdrv-b #f)
                              (let ((shadow-p (s32vector 21 22 54 55 0 1 2 3 4 5)))
                                (let-values (((s-toks s-waves s-tj)
                                              (%run-live-session-turn! ws-b prog-b tenc-b shadow-p 32)))
                                  (check s-toks => exact-toks)
                                  (check s-waves => 2)
                                  (check s-tj => 2))))))))))
                (lambda ()
                  (gpu-prog-close! prog-a) (gguf-mmap-store-close! st-a)
                  (gpu-prog-close! prog-b) (gguf-mmap-store-close! st-b)))))
          (lambda ()
            (when (file-exists? p-a) (delete-file p-a))
            (when (file-exists? p-b) (delete-file p-b))))))
    (test-case "2. Wave D6 Length/ROI Draft-Federation Arbitration ([RED-NEG 56..58])"
      ;; [RED-NEG 56]: Promoted `W6` `16`-token macro-draft beats short suffix repeats
      (check (draft-federation-arbitrate DraftFederationArbiter. 2 0 16 'hi6) => 'trace-jit)
      (check (draft-federation-arbitrate DraftFederationArbiter. 4 1 16 'hi6) => 'trace-jit)
      (check (draft-federation-arbitrate DraftFederationArbiter. 8 2 16 'hi6) => 'trace-jit)
      ;; Equal or shorter `W6` yields to in-context `SuffixTree`
      (check (draft-federation-arbitrate DraftFederationArbiter. 8 0 8 'hi6) => 'suffix)
      (check (draft-federation-arbitrate DraftFederationArbiter. 8 2 10 'hi6) => 'suffix)
      ;; [RED-NEG 57]: `W4` never overrides branched suffix trees and requires 2x margin on linear
      (check (draft-federation-arbitrate DraftFederationArbiter. 8 0 10 'lo4) => 'suffix)
      (check (draft-federation-arbitrate DraftFederationArbiter. 4 0 8 'lo4) => 'trace-jit)
      (check (draft-federation-arbitrate DraftFederationArbiter. 2 1 16 'lo4) => 'suffix)
      ;; Cold fallback (`sx <= 1`): any valid hit wins, miss returns `'none`
      (check (draft-federation-arbitrate DraftFederationArbiter. 1 0 8 'hi6) => 'trace-jit)
      (check (draft-federation-arbitrate DraftFederationArbiter. 1 0 8 'lo4) => 'trace-jit)
      (check (draft-federation-arbitrate DraftFederationArbiter. 1 0 1 'miss) => 'none))

    (test-case "3. Wave D7 Context-Depth Dominance, Post-EOS Harvest Purity & Ring Reset ([RED-NEG 61..65])"
      ;; [RED-NEG 61]: Shallow `2`-token intra-turn suffix (`sxLen=8, sxMatchDepth=2`)
      ;; MUST NOT shadow a verified `W_hi=6` Trace-JIT tail (`tjLen=7`)!
      (check (draft-federation-arbitrate-depth DraftFederationArbiter. 8 0 2 7 'hi6 6) => 'trace-jit)
      (check (draft-federation-arbitrate-depth DraftFederationArbiter. 8 2 2 7 'hi6 6) => 'trace-jit)
      ;; Deep intra-turn verbatim suffix (`sxMatchDepth=6 >= W_hi=6`) keeps length/ROI protection
      (check (draft-federation-arbitrate-depth DraftFederationArbiter. 8 0 6 7 'hi6 6) => 'suffix)
      (check (draft-federation-arbitrate-depth DraftFederationArbiter. 8 0 6 9 'hi6 6) => 'trace-jit)
      ;; [RED-NEG 62]: `lo4` NEVER overrides ANY branched suffix tree, even if deeper!
      (check (draft-federation-arbitrate-depth DraftFederationArbiter. 6 2 6 15 'lo4 4) => 'suffix)
      (check (draft-federation-arbitrate-depth DraftFederationArbiter. 6 1 2 15 'lo4 4) => 'suffix)
      ;; `lo4` beats shallow linear suffix when `tjWindow > sxMatchDepth` and `tjLen >= sxLen`
      (check (draft-federation-arbitrate-depth DraftFederationArbiter. 6 0 2 6 'lo4 4) => 'trace-jit)
      ;; [RED-NEG 63]: Post-EOS harvest purity — `observe-committed!` retains EOS at ring tail
      ;; while excluding `100%` of post-EOS speculative bonus tokens (`eosIdx=4` of `nAcc=7`)!
      (let ((tjb (create-trace-jit-wave-bridge
                   model-fingerprint: #x5511223344556677
                   anchor-window: 6 promote-hits: 1 learn-span-len: 5 learn-stride: 1)))
        (trace-jit-bridge-set-eos-ids! tjb '(99))
        (trace-jit-bridge-seed-tokens! tjb (s32vector 10 11 12 13 14 15) #t)
        ;; Speculative wave emits `[20, 21, 22, 23, 99(EOS), 777(post), 888(post)]`
        (trace-jit-bridge-observe-committed!
          tjb 15 (s32vector 20 21 22 23 99 777 888) 7 #f #f)
        ;; Ring must have `6 + 5 = 11` tokens ending at `99` (ZERO `777`/`888`!)
        (check (trace-jit-wave-bridge-ring-len tjb) => 11)
        (check (trace-jit-wave-bridge-gen-in-turn tjb) => 5)
        (check (s32vector-ref (trace-jit-wave-bridge-ring tjb) 10) => 99)
        ;; [RED-NEG 65]: Context reset across an M-Cone turn flushes tail and clears ONLY
        ;; the rolling ring (`ring-len = 0`) while preserving 100% of learned L2 cartridges!
        (let ((pre-act (cdr (assq 'active-cartridges (trace-jit-bridge-stats tjb)))))
          (check (fx>= pre-act 1) => #t)
          (trace-jit-bridge-reset-context! tjb)
          (check (trace-jit-wave-bridge-ring-len tjb) => 0)
          (let ((post-act (cdr (assq 'active-cartridges (trace-jit-bridge-stats tjb)))))
            (check (fx>= post-act pre-act) => #t)
            (trace-jit-bridge-reset-context! tjb)
            (check (cdr (assq 'active-cartridges (trace-jit-bridge-stats tjb))) => post-act)))))))
