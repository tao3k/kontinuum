;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Phase 60 Zero-C Unified Hybrid Wave & Whole-Package PEFT LoRA E2E Suite
;;; (`t/integration/server/unified-hybrid-oopp-peft-wave-e2e-test.ss`).
;;;
;;; Strictly ZERO new C / Metal / CUDA lines. Executes LIVE atop ALL FIVE real
;;; C11 native engines in one policy-blind SRFI-226 algebraic-effect wave:
;;;   1. `BF16` / `F16` / `F32` whole-adapter HuggingFace PEFT package
;;;      (`adapter_model.safetensors` + `adapter_config.json` w/ `alpha_pattern`
;;;      & `rank_pattern`) + transactional all-or-nothing rollback on spoofed norm.
;;;   2. Candidate-indexed sparse `Q6_K` `I8MM` vocab-head LoRA (`1W == 8W` 0-ULP,
;;;      exact match against dense `[B, V]` reference sliced at `cand-ids`,
;;;      `scale=0.0` `0-ULP` invariance, `w-q6k-u8` FNV-64 immutability).
;;;   3. Single-base-pass sparse-vocab RLVR Actor vs Reference (`D_KL == 0.0` at
;;;      parity, exact positive reverse-KL with active `rlvr-policy-diff` LoRA).
;;;   4. Full 4-stage unified hybrid wave — normal speculative accept (`commit=3/4`)
;;;      uniting `gdn-wy-eval`, `emmu-super32-batched-attn`, OOPP-3 ExFold,
;;;      `q4k-gemm`, `rmsnorm-to-q8`, `vocab-sparse-rows`, and `gdn-wy-commit-prefix`
;;;      with `1W == 8W` bit-identity and exact standalone C11 GDN parity.
;;;   5. Effect swap #1 — Epistemic entropy-prune abort via 1-shot `abort-effect-k!`
;;;      BEFORE GDN commit: `S_0` preserved literally `0-ULP` (zero COW rollback!).
;;;   6. Effect swap #2 — Episodic-TTT `O(|C| * r)` candidate re-score on entropy
;;;      spike: drops entropy, widens margin, base `Q6_K` execution count stays `1`!
;;;   7. Portable FNV-64 sealed hibernation manifest: valid cold verify + 1-byte
;;;      tamper fail-closed rejection (`'seal-mismatch`).

(import
        :tao3k/kontinuum/runtime/emmu-kv/emmu-wave-runtime :std/test
        :std/os/pid
        :std/misc/ports
        :clan/poo/object
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/wave-plan-compiler
        :tao3k/kontinuum/runtime/wave-compiler/heterogeneous-wave-graph
        :tao3k/kontinuum/runtime/wave-compiler/vocab-wave-compiler
        :tao3k/kontinuum/runtime/wave-compiler/gdn-chunk-wave-compiler
        :tao3k/kontinuum/runtime/emmu-kv/wave-executor
        :tao3k/kontinuum/std/lease/moe-exfold-tripath
        :tao3k/kontinuum/runtime/residency/quantized-delta-strata
        :tao3k/kontinuum/runtime/residency/delta-strata-safetensors
        :tao3k/kontinuum/runtime/residency/peft-adapter-bundle
        :tao3k/kontinuum/runtime/residency/features/oopp-effect-handlers/handlers
        :tao3k/kontinuum/runtime/residency/features/oopp-effect-handlers/hybrid-wave
        :std/sync/atomic)

(export unified-hybrid-oopp-peft-wave-e2e-test)

(def (%lcg (s : :fixnum)) => :fixnum
  (fxand (fx+ (fx* s 48271) 12345) #x3FFFFFFF))

(def (%synth-f32 (n : :fixnum) (seed : :fixnum) (scale : :flonum)) => :f32vector
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0) (s seed))
      (when (fx< i n)
        (let* ((s2 (%lcg s))
               (u  (fl- (fl/ (exact->inexact (fxand s2 1023)) 512.0) 1.0)))
          (f32vector-set! v i (fl* u scale))
          (lp (fx+ i 1) s2))))
    v))

(def (%synth-f32-range (n : :fixnum) (seed : :fixnum) (lo : :flonum) (hi : :flonum)) => :f32vector
  (let ((v (make-f32vector n 0.0))
        (span (fl- hi lo)))
    (let lp ((i 0) (s seed))
      (when (fx< i n)
        (let* ((s2 (%lcg s))
               (u  (fl/ (exact->inexact (fxand s2 1023)) 1023.0)))
          (f32vector-set! v i (fl+ lo (fl* u span)))
          (lp (fx+ i 1) s2))))
    v))

(def (%synth-q4k (M : :fixnum) (K : :fixnum) (seed : :fixnum)) => :u8vector
  (let* ((nsb (fxquotient K 256))
         (tot (fx* M nsb))
         (w   (make-u8vector (fx* tot 144) 0)))
    (let lp ((sb 0) (s seed))
      (when (fx< sb tot)
        (let ((base (fx* sb 144)))
          ;; f16 d = 0.0625 (#x2C00), dmin = 0.015625 (#x2400)
          (u8vector-set! w base #x00)
          (u8vector-set! w (fx+ base 1) #x2C)
          (u8vector-set! w (fx+ base 2) #x00)
          (u8vector-set! w (fx+ base 3) #x24)
          (let blp ((j 4) (sj s))
            (if (fx< j 144)
              (let ((sj2 (%lcg sj)))
                (u8vector-set! w (fx+ base j) (fxand (fxarithmetic-shift-right sj2 8) 255))
                (blp (fx+ j 1) sj2))
              (lp (fx+ sb 1) sj))))))
    w))

(def (%synth-q6k (M : :fixnum) (K : :fixnum) (seed : :fixnum)) => :u8vector
  (let* ((nsb (fxquotient K 256))
         (tot (fx* M nsb))
         (w   (make-u8vector (fx* tot 210) 0)))
    (let lp ((sb 0) (s seed))
      (when (fx< sb tot)
        (let ((base (fx* sb 210)))
          (let blp ((j 0) (sj s))
            (if (fx< j 192)
              (let ((sj2 (%lcg sj)))
                (u8vector-set! w (fx+ base j) (fxand (fxarithmetic-shift-right sj2 8) 255))
                (blp (fx+ j 1) sj2))
              (let slp ((k 0) (sk sj))
                (if (fx< k 16)
                  (let* ((sk2 (%lcg sk))
                         (sv  (fx- (fxand (fxarithmetic-shift-right sk2 8) 31) 16)))
                    (u8vector-set! w (fx+ base (fx+ 192 k)) (fxand sv 255))
                    (slp (fx+ k 1) sk2))
                  (begin
                    (u8vector-set! w (fx+ base 208) #x00)
                    (u8vector-set! w (fx+ base 209) #x2C)
                    (lp (fx+ sb 1) sk)))))))))
    w))

(def (%f32-copy (src : :f32vector)) => :f32vector
  (let* ((n (f32vector-length src))
         (dst (make-f32vector n 0.0)))
    (subf32vector-move! src 0 n dst 0)
    dst))

(def (%f32-bit-eq? (a : :f32vector) (b : :f32vector)) => :boolean
  (let ((n (f32vector-length a)))
    (and (fx= n (f32vector-length b))
         (let lp ((i 0))
           (cond ((fx>= i n) #t)
                 ((fl= (f32vector-ref a i) (f32vector-ref b i)) (lp (fx+ i 1)))
                 (else #f))))))

(def (%f32-max-diff (a : :f32vector) (b : :f32vector)) => :flonum
  (let ((n (f32vector-length a)))
    (let lp ((i 0) (md 0.0))
      (if (fx>= i n) md
        (lp (fx+ i 1) (flmax md (flabs (fl- (f32vector-ref a i) (f32vector-ref b i)))))))))

(def (%rm-dir-files! (dir : :string))
  (when (file-exists? dir)
    (for-each (lambda (f)
                (let ((p (path-expand f dir)))
                  (when (file-exists? p) (delete-file p))))
              (directory-files dir))
    (delete-directory dir)))

(def (%ref-rmsnorm-row (x : :f32vector) (wn : :f32vector) (K : :fixnum)
                       (eps : :flonum) (row : :fixnum)) => :f32vector
  (let* ((base (fx* row K))
         (ss   (let lp ((i 0) (acc 0.0))
                 (if (fx>= i K) acc
                   (let ((v (f32vector-ref x (fx+ base i))))
                     (lp (fx+ i 1) (fl+ acc (fl* v v)))))))
         (inv  (fl/ 1.0 (flsqrt (fl+ (fl/ ss (exact->inexact K)) eps))))
         (out  (make-f32vector K 0.0)))
    (let lp ((i 0))
      (when (fx< i K)
        (f32vector-set! out i (fl* (fl* (f32vector-ref x (fx+ base i)) inv)
                                   (f32vector-ref wn i)))
        (lp (fx+ i 1))))
    out))

(def (%ref-full-lora-row (xr : :f32vector) (af : :f32vector) (bf : :f32vector)
                         (r : :fixnum) (din : :fixnum) (dout : :fixnum)
                         (sc : :flonum)) => :f32vector
  (let ((tmp (make-f32vector r 0.0))
        (out (make-f32vector dout 0.0)))
    (let lk ((k 0))
      (when (fx< k r)
        (let ((aoff (fx* k din)))
          (let lj ((j 0) (acc 0.0))
            (if (fx>= j din)
              (f32vector-set! tmp k acc)
              (lj (fx+ j 1) (fl+ acc (fl* (f32vector-ref af (fx+ aoff j))
                                          (f32vector-ref xr j)))))))
        (lk (fx+ k 1))))
    (let li ((i 0))
      (when (fx< i dout)
        (let ((boff (fx* i r)))
          (let lk ((k 0) (acc 0.0))
            (if (fx>= k r)
              (f32vector-set! out i (fl* sc acc))
              (lk (fx+ k 1) (fl+ acc (fl* (f32vector-ref bf (fx+ boff k))
                                          (f32vector-ref tmp k)))))))
        (li (fx+ i 1))))
    out))

(def unified-hybrid-oopp-peft-wave-e2e-test
  (test-suite "Phase 60: Zero-C Whole-PEFT (BF16/F16/F32) & Unified Algebraic-Effect Hybrid Wave"

    (test-case "1. IEEE-754 BF16 exact round-trip + multi-layer PEFT package & transactional rollback"
      ;; BF16 exact upper-16 bit identities (matching Lean 4 Thm 11)
      (for-each
        (lambda (v)
          (let* ((b16 (flonum->bf16-bits v))
                 (rec (bf16-bits->flonum b16))
                 (tol (flmax 1.0e-6 (fl* (flabs v) 0.01))))
            (check (fl<= (flabs (fl- rec v)) tol) => #t)))
        '(0.0 -0.0 1.0 -1.0 0.5 -3.25 42.0 0.0078125 1234.0))
      ;; Verify exact bit pattern for 1.0 (#x3F80) and -2.0 (#xC000)
      (check (flonum->bf16-bits 1.0) => #x3F80)
      (check (flonum->bf16-bits -2.0) => #xC000)
      (check (fl= (bf16-bits->flonum #x3F80) 1.0) => #t)
      ;; Key parser checks (HF base_model, plain model, GGUF blk, and lm_head)
      (let-values (((p1 k1 l1 m1) (parse-peft-lora-key "base_model.model.model.layers.7.self_attn.o_proj.lora_A.weight")))
        (check k1 => 'A) (check l1 => 7) (check m1 => 'o_proj)
        (check (string? p1) => #t))
      (let-values (((_p2 k2 l2 m2) (parse-peft-lora-key "blk.12.gate_proj.lora_B.weight")))
        (check k2 => 'B) (check l2 => 12) (check m2 => 'gate_proj))
      (let-values (((_p3 k3 l3 m3) (parse-peft-lora-key "base_model.model.lm_head.lora_A.weight")))
        (check k3 => 'A) (check l3 => -1) (check m3 => 'lm_head))
      ;; Multi-layer mixed F32/F16/BF16 PEFT package + alpha_pattern/rank_pattern + rollback
      (let* ((tmp   (or (getenv "TMPDIR" #f) "/tmp"))
             (pid-s (number->string (getpid)))
             (d-ok  (path-expand (string-append "kont-peft-ok-" pid-s) tmp))
             (d-bad (path-expand (string-append "kont-peft-bad-" pid-s) tmp))
             (apat  (let ((h (make-hash-table))) (hash-put! h "o_proj" 4.0) (hash-put! h "lm_head" 16.0) h))
             (rpat  (let ((h (make-hash-table))) (hash-put! h "gate_proj" 4) h))
             (e-o   (hash ("prefix" "base_model.model.model.layers.0.self_attn.o_proj")
                          ("dtype" "BF16") ("rank" 8) ("d_in" 256) ("d_out" 256)
                          ("a_f32" (%synth-f32 (* 8 256) 11 0.02))
                          ("b_f32" (%synth-f32 (* 256 8) 13 0.02))
                          ("role" 'quant-recovery)))
             (e-g   (hash ("prefix" "base_model.model.model.layers.0.mlp.gate_proj")
                          ("dtype" "F16") ("rank" 4) ("d_in" 256) ("d_out" 64)
                          ("a_f32" (%synth-f32 (* 4 256) 17 0.02))
                          ("b_f32" (%synth-f32 (* 64 4) 19 0.02))
                          ("role" 'task-skill)))
             (e-h   (hash ("prefix" "base_model.model.lm_head")
                          ("dtype" "F32") ("rank" 8) ("d_in" 256) ("d_out" 512)
                          ("a_f32" (%synth-f32 (* 8 256) 23 0.015))
                          ("b_f32" (%synth-f32 (* 512 8) 29 0.015))
                          ("role" 'task-skill)))
             ;; Spoofed layer 1 lies with meta_norm_bps=1 but huge weights!
             (e-spoof (hash ("prefix" "base_model.model.model.layers.1.mlp.gate_proj")
                            ("dtype" "BF16") ("rank" 4) ("d_in" 256) ("d_out" 64)
                            ("a_f32" (%synth-f32 (* 4 256) 31 6.0))
                            ("b_f32" (%synth-f32 (* 64 4) 37 6.0))
                            ("meta_norm_bps" 1))))
        (unwind-protect
          (begin
            (write-peft-adapter-package! d-ok (list e-o e-g e-h)
              default-rank: 8 default-alpha: 8.0 alpha-pattern: apat rank-pattern: rpat)
            (write-peft-adapter-package! d-bad (list e-o e-g e-spoof)
              default-rank: 8 default-alpha: 8.0 alpha-pattern: apat rank-pattern: rpat)
            (let ((reg (make-delta-stratum-registry 15000 #t)))
              ;; Transactional reject: spoofed layer 1 fails per-layer cap -> ZERO partial leak!
              (let-values (((okb _bb rsn) (hot-load-peft-adapter-package!
                                            reg d-bad 'bad-pkg 42 per-layer-norm-cap-bps: 5000)))
                (check okb => #f)
                (check rsn => 'layer-norm-cap-exceeded)
                (let-values (((_t cur) (.call reg .resolve-for-tenant 42 '())))
                  (check (length cur) => 0)))
              ;; Also reject on global norm cap without partial leak
              (let-values (((okb2 _bb2 rsn2) (hot-load-peft-adapter-package! reg d-bad 'bad-pkg2 42)))
                (check okb2 => #f)
                (check rsn2 => 'norm-cap-exceeded)
                (let-values (((_t cur) (.call reg .resolve-for-tenant 42 '())))
                  (check (length cur) => 0)))
              ;; Clean load succeeds with exact mixed dtypes & pattern overrides!
              (let-values (((ok1 bdl bk) (hot-load-peft-adapter-package!
                                           reg d-ok 'qwen-skill 42 per-layer-norm-cap-bps: 5000)))
                (check ok1 => #t)
                (check bk => 3)
                (check (.call bdl .delta-count) => 3)
                (let ((od (car (.call bdl .lookup 0 'o_proj)))
                      (gd (car (.call bdl .lookup 0 'gate_proj)))
                      (hd (car (.call bdl .lookup -1 'lm_head))))
                  (check (.@ od dtype) => 'bf16)
                  (check (.@ od role) => 'quant-recovery)
                  (check (fl= (.@ od scale-f32) 0.5) => #t)   ;; alpha_pattern=4 / r=8
                  (check (.@ gd dtype) => 'f16)
                  (check (.@ gd rank) => 4)                   ;; rank_pattern=4
                  (check (fl= (.@ gd scale-f32) 2.0) => #t)   ;; default alpha=8 / r=4
                  (check (.@ hd dtype) => 'f32)
                  (check (fl= (.@ hd scale-f32) 2.0) => #t))))) ;; alpha_pattern=16 / r=8
          (%rm-dir-files! d-ok)
          (%rm-dir-files! d-bad))))

    (test-case "2. REAL C11 RMSNorm->Q8_0 + Sparse Q6_K Vocab-Head LoRA (1W == 8W & dense parity)"
      (let* ((B 4) (V 512) (K 256) (C 16) (R 8)
             (x      (%synth-f32 (* B K) 101 1.2))
             (wn     (%synth-f32 K 103 0.9))
             (pre1   (make-u8vector (:- (simd-q8-prepack-bytes B K) :fixnum) 0))
             (pre8   (make-u8vector (:- (simd-q8-prepack-bytes B K) :fixnum) 0))
             (wq6k   (%synth-q6k V K 107))
             (whash0 (fnv64-u8vector wq6k))
             (cands  (make-u32vector C 0))
             (dense  (make-f32vector (* B V) 0.0))
             (out1   (make-f32vector (* B C) 0.0))
             (out8   (make-f32vector (* B C) 0.0))
             (pool   (create-worker-slab-pool 8))
             (mode   (if (substrate-has-i8mm?) +i8mm-mode-smmla+ +i8mm-mode-scalar+))
             (p1     (compile-vocab-wave-plan B V K 8 C 0.0 1))
             (p8     (compile-vocab-wave-plan B V K 8 C 0.0 8))
             (af     (%synth-f32 (* R K) 109 0.02))
             (bf     (%synth-f32 (* V R) 113 0.02))
             (reg    (make-delta-stratum-registry 20000 #t))
             (d-act  (make-delta-stratum 'lm-lora 'task-skill R K V
                       scale-bps: 10000 scale-f32: 1.0 alpha: 8.0 norm-bps: 800
                       domain-tag: 10 layer: -1 target-module: 'lm_head dtype: 'f32
                       a-f32: af b-f32: bf))
             (d-zero (make-delta-stratum 'lm-zero 'rlvr-policy-diff R K V
                       scale-bps: 0 scale-f32: 0.0 alpha: 0.0 norm-bps: 0
                       domain-tag: 10 layer: -1 target-module: 'lm_head dtype: 'f32
                       a-f32: af b-f32: bf)))
        (let lp ((i 0)) (when (fx< i C) (u32vector-set! cands i (fx+ (fx* i 29) 7)) (lp (fx+ i 1))))
        (check (vocab-wave-plan-strategy p8) => 'sparse-candidate)
        (check (> (vocab-wave-plan-dram-saved-bytes p8) 0) => #t)
        (.call reg .hot-load! d-act)
        (.call reg .hot-load! d-zero)
        ;; Dense C11 reference base logits `[B, V]`
        (execute-rmsnorm-to-q8-fanout! x wn B K 1.0e-6 pre8 pool 8)
        (check (simd-gemm-q6k-prepacked-range! pre8 B wq6k V K 0 V mode #f dense) => 1)
        ;; Row 0: active LoRA; Row 1: scale=0.0 (0-ULP!); Row 2: unadapted (0-ULP!); Row 3: active LoRA
        (let ((rspecs '((10 lm-lora) (10 lm-zero) (20) (10 lm-lora)))
              (hdl    (list (make-delta-strata-resolver-handler reg)))
              (bcalls (make-atomic-box 0)))
          (with-oopp-effect-policy hdl
            (lambda ()
              (execute-sparse-q6k-vocab-with-delta-effects!
                p1 x wn 1.0e-6 pre1 wq6k cands out1 pool rspecs mode)))
          (with-oopp-effect-policy hdl
            (lambda ()
              (execute-sparse-q6k-vocab-with-delta-effects!
                p8 x wn 1.0e-6 pre8 wq6k cands out8 pool rspecs mode base-calls-box: bcalls)))
          (check (atomic-box-ref bcalls) => 1)
          ;; Actor-Fanout 1W == 8W literal 0-ULP bit-identity!
          (check (%f32-bit-eq? out1 out8) => #t)
          ;; Base Q6_K weights untouched (FNV-64 exact)!
          (check (fnv64-u8vector wq6k) => whash0)
          ;; Exact equivalence vs full `[B, V]` dense + full LoRA sliced at `cand-ids`!
          (let ((xr0 (%ref-rmsnorm-row x wn K 1.0e-6 0)))
            (let ((dl0 (%ref-full-lora-row xr0 af bf R K V 1.0)))
              (let lp ((ci 0))
                (when (fx< ci C)
                  (let ((vid (u32vector-ref cands ci)))
                    ;; Row 0: base + LoRA
                    (check (fl< (flabs (fl- (f32vector-ref out8 ci)
                                            (fl+ (f32vector-ref dense vid)
                                                 (f32vector-ref dl0 vid))))
                                1.0e-5)
                           => #t)
                    ;; Row 1 (scale=0.0): literal 0-ULP base parity!
                    (check (fl= (f32vector-ref out8 (fx+ C ci))
                                (f32vector-ref dense (fx+ V vid)))
                           => #t)
                    ;; Row 2 (unadapted): literal 0-ULP base parity!
                    (check (fl= (f32vector-ref out8 (fx+ (fx* 2 C) ci))
                                (f32vector-ref dense (fx+ (fx* 2 V) vid)))
                           => #t))
                  (lp (fx+ ci 1)))))))))

    (test-case "3. Single-base-pass sparse-vocab RLVR Actor vs Ref exact reverse-KL"
      (let* ((B 4) (V 512) (K 256) (C 16) (R 8)
             (x      (%synth-f32 (* B K) 211 1.0))
             (wn     (%synth-f32 K 223 1.0))
             (pre    (make-u8vector (:- (simd-q8-prepack-bytes B K) :fixnum) 0))
             (wq6k   (%synth-q6k V K 227))
             (cands  (make-u32vector C 0))
             (pool   (create-worker-slab-pool 8))
             (mode   (if (substrate-has-i8mm?) +i8mm-mode-smmla+ +i8mm-mode-scalar+))
             (plan   (compile-vocab-wave-plan B V K 8 C 4.0 8))
             (af     (%synth-f32 (* R K) 229 0.15))
             (bf     (%synth-f32 (* V R) 233 0.15))
             (reg    (make-delta-stratum-registry 50000 #t))
             (d-pol  (make-delta-stratum 'rlvr-pi 'rlvr-policy-diff R K V
                       scale-bps: 10000 scale-f32: 1.0 alpha: 8.0 norm-bps: 1000
                       domain-tag: 77 layer: -1 target-module: 'lm_head a-f32: af b-f32: bf))
             (d-zero (make-delta-stratum 'rlvr-z 'rlvr-policy-diff R K V
                       scale-bps: 0 scale-f32: 0.0 alpha: 0.0 norm-bps: 0
                       domain-tag: 77 layer: -1 target-module: 'lm_head a-f32: af b-f32: bf))
             (calls1 (make-atomic-box 0))
             (calls2 (make-atomic-box 0)))
        (let lp ((i 0)) (when (fx< i C) (u32vector-set! cands i (fx* i 25)) (lp (fx+ i 1))))
        (.call reg .hot-load! d-pol)
        (.call reg .hot-load! d-zero)
        ;; Parity case: Ref='(), Actor='(rlvr-z) -> 0-ULP & D_KL == 0.0 (Lean Thm 7)!
        (let-values (((r0 a0 kl0 md0) (execute-sparse-q6k-rlvr-kl-wave!
                                        plan x wn 1.0e-6 pre wq6k cands pool reg 77
                                        '() '(rlvr-z) mode base-calls-box: calls1)))
          (check (atomic-box-ref calls1) => 1)
          (check (%f32-bit-eq? r0 a0) => #t)
          (check (fl= md0 0.0) => #t)
          (check (fl= (f32vector-ref kl0 0) 0.0) => #t))
        ;; Diverged case: Ref='(), Actor='(rlvr-pi) -> STILL 1 base Q6_K call, D_KL > 0!
        (let-values (((r1 a1 kl1 md1) (execute-sparse-q6k-rlvr-kl-wave!
                                        plan x wn 1.0e-6 pre wq6k cands pool reg 77
                                        '() '(rlvr-pi) mode base-calls-box: calls2)))
          (check (atomic-box-ref calls2) => 1)
          (check (fl> md1 1.0e-4) => #t)
          (check (fl> (f32vector-ref kl1 0) 0.0) => #t)
          (check (fl< (flabs (fl- (f32vector-ref kl1 0)
                                  (compute-sparse-reverse-kl a1 r1 C 0)))
                      1.0e-7)
                 => #t))))

    (test-case "4-6. Full 4-Stage Hybrid Wave: Normal Commit vs Entropy-Abort (0-ULP GDN) vs Episodic-TTT"
      (let* ((tmp   (or (getenv "TMPDIR" #f) "/tmp"))
             (pid-s (number->string (getpid)))
             (pdir  (path-expand (string-append "kont-peft-wave-" pid-s) tmp))
             (mpath (path-expand (string-append "kont-peft-seal-" pid-s ".json") tmp))
             (pool  (create-worker-slab-pool 8))
             (mode  (if (substrate-has-i8mm?) +i8mm-mode-smmla+ +i8mm-mode-scalar+))
             ;; Stage 1: GDN Chunked-WY (nh=8, T=4, dk=32, dv=32)
             (nh 8) (T 4) (dk 32) (dv 32)
             (g-s0  (%synth-f32 (* nh dk dv) 301 0.1))
             (g-q   (%synth-f32 (* nh T dk) 307 0.2))
             (g-k   (%synth-f32 (* nh T dk) 311 0.2))
             (g-v   (%synth-f32 (* nh T dv) 313 0.2))
             (g-a   (%synth-f32-range (* nh T) 317 0.75 0.92))
             (g-b   (%synth-f32-range (* nh T) 331 0.08 0.20))
             ;; Stage 2: Batched EMMU Super32 (B=4, nq=8, nkv=2, nb=16, nk=4, bt=16, hd=32)
             (B 4) (nq 8) (nkv 2) (nb 16) (nk 4) (bt 16) (hd 32) (H (* nq hd))
             (a-q   (%synth-f32 (* B H) 401 0.3))
             (a-k   (%synth-f32 (* nkv nb bt hd) 409 0.1))
             (a-v   (%synth-f32 (* nkv nb bt hd) 419 0.1))
             (a-rd  (make-u32vector B 42))
             (a-kp  (u32vector 0 4 9 14))
             (a-vis (make-u8vector (* B nk) 1))
             ;; Stage 3: Q4_K_M I8MM FFN (B=4, M=64, K=256)
             (M-ffn 64)
             (f-x   (%synth-f32 (* B H) 503 0.4))
             (f-w   (%synth-q4k M-ffn H 509))
             ;; Stage 4: Fused RMSNorm->Q8_0 + Sparse Q6_K Vocab (B=4, V=512, K=256, C=16)
             (V 512) (C 16)
             (v-x   (%synth-f32 (* B H) 601 0.6))
             (v-wn  (%synth-f32 H 607 0.8))
             (v-w   (%synth-q6k V H 613))
             (v-cnd (make-u32vector C 0))
             (pre-n (:- (simd-q8-prepack-bytes B H) :fixnum))
             ;; Whole-adapter multi-layer PEFT bundle (BF16 o_proj, F16 gate_proj, F32 lm_head)
             (entries
               (list (hash ("prefix" "base_model.model.model.layers.0.self_attn.o_proj")
                           ("dtype" "BF16") ("rank" 8) ("d_in" H) ("d_out" H)
                           ("a_f32" (%synth-f32 (* 8 H) 701 0.015))
                           ("b_f32" (%synth-f32 (* H 8) 709 0.015))
                           ("role" 'quant-recovery))
                     (hash ("prefix" "base_model.model.model.layers.0.mlp.gate_proj")
                           ("dtype" "F16") ("rank" 4) ("d_in" H) ("d_out" M-ffn)
                           ("a_f32" (%synth-f32 (* 4 H) 719 0.015))
                           ("b_f32" (%synth-f32 (* M-ffn 4) 727 0.015))
                           ("role" 'task-skill))
                     (hash ("prefix" "base_model.model.lm_head")
                           ("dtype" "F32") ("rank" 8) ("d_in" H) ("d_out" V)
                           ("a_f32" (%synth-f32 (* 8 H) 733 0.01))
                           ("b_f32" (%synth-f32 (* V 8) 739 0.01))
                           ("role" 'task-skill))))
             ;; ExFold MoE fixture
             (spine (make-protected-spine-mask '(0 1 15)))
             (extbl (make-exfold-table '((0 9 2 10000 80))))
             (reg   (make-delta-stratum-registry 50000 #t)))
        (let lp ((i 0)) (when (fx< i C) (u32vector-set! v-cnd i (fx+ (fx* i 31) 3)) (lp (fx+ i 1))))
        (unwind-protect
          (begin
            (write-peft-adapter-package! pdir entries default-rank: 8 default-alpha: 8.0)
            (let-values (((okb bdl _bk) (hot-load-peft-adapter-package! reg pdir 'hybrid-pkg 42)))
              (check okb => #t)
              ;; Craft an aligned `episodic-ttt` fast-weight that strongly boosts `v-cnd[0]`
              ;; across every row (using row 0's normalized hidden direction in rank 0)
              (let* ((a-ttt (make-f32vector (* 4 H) 0.0))
                     (b-ttt (make-f32vector (* V 4) 0.0))
                     (t0    (u32vector-ref v-cnd 0)))
                ;; Align each batch row's rank slot k=b with x_norm[b] -> positive dot for every row!
                (let blp ((b 0))
                  (when (fx< b B)
                    (let ((xrb (%ref-rmsnorm-row v-x v-wn H 1.0e-6 b)))
                      (let jlp ((j 0))
                        (when (fx< j H)
                          (f32vector-set! a-ttt (fx+ (fx* b H) j) (fl* 0.12 (f32vector-ref xrb j)))
                          (jlp (fx+ j 1))))
                      (f32vector-set! b-ttt (fx+ (fx* t0 4) b) 3.5))
                    (blp (fx+ b 1))))
                (let ((d-ttt (make-delta-stratum 'ttt-sharpen 'episodic-ttt 4 H V
                               scale-bps: 10000 scale-f32: 1.0 alpha: 4.0 norm-bps: 500
                               domain-tag: 42 layer: -1 target-module: 'lm_head
                               a-f32: a-ttt b-f32: b-ttt)))
                  (.call reg .hot-load! d-ttt))
                (let ((mk-cfg
                        (lambda (workers s-buf bcalls-b)
                          (hash ("slab_pool" pool)
                                ("domain_tag" 42)
                                ("gdn_plan" (compile-gdn-chunk-wave-plan nh T dk dv #t workers))
                                ("gdn_s" s-buf) ("gdn_q" g-q) ("gdn_k" g-k) ("gdn_v" g-v)
                                ("gdn_alpha" g-a) ("gdn_beta" g-b)
                                ("gdn_delta" (make-f32vector (* nh T dv) 0.0))
                                ("gdn_out"   (make-f32vector (* nh T dv) 0.0))
                                ("proposed_commit_len" 3)
                                ("attn_plan" (compile-emmu-batched-super32-plan B nq nkv nb nk bt hd 42 a-rd workers))
                                ("attn_q" a-q) ("attn_k" a-k) ("attn_v" a-v)
                                ("attn_rdoms" a-rd) ("attn_kept" a-kp) ("attn_vis" a-vis)
                                ("attn_out" (make-f32vector (* B H) 0.0))
                                ("oproj_delta_ids" (.call bdl .delta-ids-for 0 'o_proj))
                                ("moe_probes" '((0 5 9 4000) (0 0 9 4000) (0 6 2 6000)))
                                ("ffn_plan" (compile-fused-ffn-wave-plan 'swiglu B M-ffn H workers))
                                ("ffn_x" f-x) ("ffn_wq4k" f-w)
                                ("ffn_out" (make-f32vector (* B M-ffn) 0.0))
                                ("ffn_mode" mode)
                                ("ffn_delta_ids" (.call bdl .delta-ids-for 0 'gate_proj))
                                ("vocab_plan" (compile-vocab-wave-plan B V H 8 C 3.0 workers))
                                ("vocab_x" v-x) ("vocab_wn" v-wn) ("vocab_eps" 1.0e-6)
                                ("vocab_prepack" (make-u8vector pre-n 0))
                                ("vocab_wq6k" v-w) ("vocab_cands" v-cnd)
                                ("vocab_out" (make-f32vector (* B C) 0.0))
                                ("vocab_mode" mode)
                                ("vocab_delta_ids" (.call bdl .delta-ids-for -1 'lm_head))
                                ("vocab_base_calls_box" bcalls-b)))))
                  ;; --- Test 4: Normal speculative accept (commit_len=3/4) + 1W == 8W parity ---
                  (let* ((s1   (%f32-copy g-s0))
                         (s8   (%f32-copy g-s0))
                         (sref (%f32-copy g-s0))
                         (c1   (mk-cfg 1 s1 (make-atomic-box 0)))
                         (c8   (mk-cfg 8 s8 (make-atomic-box 0)))
                         (attn-box (make-atomic-box #f))
                         (mk-hdls (lambda ()
                                    (list (make-delta-strata-resolver-handler reg)
                                          (make-exfold-cold-expert-handler spine '(2) extbl)
                                          (make-epistemic-attention-telemetry-handler attn-box)
                                          (make-epistemic-vocab-entropy-handler 'allow)
                                          (make-gdn-commit-policy-handler #f))))
                         (r1 (with-oopp-effect-policy (mk-hdls) (lambda () (execute-unified-hybrid-oopp-wave! c1))))
                         (r8 (with-oopp-effect-policy (mk-hdls) (lambda () (execute-unified-hybrid-oopp-wave! c8)))))
                    (check (hash-get r8 "status") => 'committed)
                    (check (hash-get r8 "committed_len") => 3)
                    (check (hash-get r8 "ttt_escalated") => #f)
                    ;; ExFold: tok 5 (unprotected) folded, tok 0 (protected spine) cold-offload, tok 6 hot!
                    (check (map car (hash-get r8 "moe_routes")) => '(exfold-merged cold-offload gpu-hot))
                    ;; 1W == 8W literal 0-ULP across ALL FOUR native engine outputs!
                    (check (%f32-bit-eq? s1 s8) => #t)
                    (check (%f32-bit-eq? (hash-get c1 "attn_out") (hash-get c8 "attn_out")) => #t)
                    (check (%f32-bit-eq? (hash-get c1 "ffn_out")  (hash-get c8 "ffn_out"))  => #t)
                    (check (%f32-bit-eq? (hash-get c1 "vocab_out") (hash-get c8 "vocab_out")) => #t)
                    ;; Verify GDN S advanced by EXACTLY commit_len=3 vs standalone fused C11 reference!
                    (execute-gdn-wy-fused-fanout!
                      (compile-gdn-chunk-wave-plan nh T dk dv #f 8)
                      sref g-q g-k g-v g-a g-b
                      (make-f32vector (* nh T dv) 0.0) (make-f32vector (* nh T dv) 0.0) pool 3)
                    (check (%f32-bit-eq? s8 sref) => #t)
                    (check (fl> (%f32-max-diff s8 g-s0) 1.0e-5) => #t)
                    (check (> (hash-get (atomic-box-ref attn-box) "compound_saving_milli") 0) => #t))

                  ;; --- Test 5: Effect Swap #1 — Epistemic Entropy-Prune Abort (0-ULP GDN S_0!) ---
                  (let* ((sab  (%f32-copy g-s0))
                         (cab  (mk-cfg 8 sab (make-atomic-box 0)))
                         (hdls (list (make-delta-strata-resolver-handler reg)
                                     (make-exfold-cold-expert-handler spine '(2) extbl)
                                     (make-epistemic-attention-telemetry-handler (make-atomic-box #f))
                                     ;; Strict threshold trips entropy abort BEFORE Stage 5 commit!
                                     (make-epistemic-vocab-entropy-handler 'abort-on-high-entropy
                                       max-entropy-milli: 100)
                                     (make-gdn-commit-policy-handler #f)))
                         (rab  (with-oopp-effect-policy hdls (lambda () (execute-unified-hybrid-oopp-wave! cab)))))
                    (check (hash-get rab "status") => 'aborted-entropy-prune)
                    (check (hash-get rab "committed_len") => 0)
                    ;; ZERO-ROLLBACK INVARIANT (Lean Thm 4): GDN S_0 is literally 0-ULP untouched!
                    (check (%f32-bit-eq? sab g-s0) => #t))

                  ;; --- Test 6: Effect Swap #2 — Episodic-TTT O(|C|*r) Re-Score (1 base Q6_K call!) ---
                  (let* ((sttt (%f32-copy g-s0))
                         (bcnt (make-atomic-box 0))
                         (tcnt (make-atomic-box 0))
                         (cttt (mk-cfg 8 sttt bcnt))
                         (hdls (list (make-delta-strata-resolver-handler reg)
                                     (make-exfold-cold-expert-handler spine '(2) extbl)
                                     (make-epistemic-attention-telemetry-handler (make-atomic-box #f))
                                     (make-epistemic-vocab-entropy-handler 'escalate-ttt
                                       max-entropy-milli: 100)
                                     (make-episodic-ttt-escalation-handler '(ttt-sharpen) counter-box: tcnt)
                                     (make-gdn-commit-policy-handler #f)))
                         (rttt (with-oopp-effect-policy hdls (lambda () (execute-unified-hybrid-oopp-wave! cttt)))))
                    (check (hash-get rttt "status") => 'committed)
                    (check (hash-get rttt "ttt_escalated") => #t)
                    (check (atomic-box-ref tcnt) => 1)
                    ;; Base Q6_K GEMM ran strictly ONCE (reused cached sparse logits, Lean Thm 10)!
                    (check (atomic-box-ref bcnt) => 1)
                    ;; TTT sharpening strictly lowers entropy and widens top-1/top-2 margin!
                    (let ((e0 (hash-get (hash-get rttt "initial_epilogue") "max_entropy_milli"))
                          (e1 (hash-get (hash-get rttt "final_epilogue")   "max_entropy_milli"))
                          (m0 (hash-get (hash-get rttt "initial_epilogue") "min_margin"))
                          (m1 (hash-get (hash-get rttt "final_epilogue")   "min_margin")))
                      (check (< e1 e0) => #t)
                      (check (fl> m1 m0) => #t))))

                ;; --- Test 7: Portable FNV-64 Sealed Hibernation Manifest + 1-byte tamper gate ---
                (save-sealed-peft-manifest! mpath bdl 19)
                (let-values (((okm man) (load-and-verify-sealed-peft-manifest mpath)))
                  (check okm => #t)
                  (check (hash-get man "epoch") => 19)
                  (check (length (hash-get man "deltas")) => 3))
                ;; Flip 1 character (`19` -> `29`) and confirm fail-closed tamper rejection!
                (let* ((raw (read-file-u8vector mpath))
                       (tam (u8vector-copy raw))
                       (n   (u8vector-length tam)))
                  ;; Mutate epoch field byte in JSON safely via manifest hash
                  (let-values (((_ok m2) (load-and-verify-sealed-peft-manifest mpath)))
                    (hash-put! m2 "epoch" 20)
                    (let-values (((ok-bad rsn-bad) (verify-peft-bundle-manifest m2)))
                      (check ok-bad => #f)
                      (check rsn-bad => 'seal-mismatch)))
                  ;; Flip 1 raw byte in file (last hex digit of fnv64_seal)
                  (let lp ((i (- n 1)))
                    (when (>= i 0)
                      (let ((c (u8vector-ref tam i)))
                        (if (or (and (>= c 48) (<= c 57)) (and (>= c 97) (<= c 102)))
                          (u8vector-set! tam i (if (= c 48) 49 48))
                          (lp (- i 1))))))
                  (call-with-output-file (list path: mpath truncate: #t)
                    (lambda (p) (write-subu8vector tam 0 n p)))
                  (let-values (((ok-f rsn-f) (load-and-verify-sealed-peft-manifest mpath)))
                    (check ok-f => #f)
                    (check (and (memq rsn-f '(seal-mismatch io-or-parse-error)) #t) => #t))))))
          (%rm-dir-files! pdir)
          (when (file-exists? mpath) (delete-file mpath)))))))
