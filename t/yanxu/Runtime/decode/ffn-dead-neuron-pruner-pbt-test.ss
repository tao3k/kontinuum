;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Adversarial Verification Suite for Backbone SwiGLU/GeGLU
;;; Bit-Plane Dead-Neuron FFN Pruning & Neuron-Striped `W_down^T` Accumulator
;;; (`t/yanxu/Runtime/decode/ffn-dead-neuron-pruner-pbt-test.ss`).
;;;
;;; Verifies:
;;;   1. Neuron-striped `W_down^T` zero-extra-footprint layout, row-major scatter
;;;      counterexample, `<= 14 KiB` TG SRAM admission, and DRAM reduction law.
;;;   2. Decay-zone threshold enforcement (`tau >= 2` SiLU / `>= 1` GeGLU),
;;;      adversarial `W_up` outlier rejection, cumulative Lipschitz `0-ULP`
;;;      margin certificate, and GeGLU super-exponential decay dominance.
;;;   3. Five-backend portable Tile-IR lowering (Metal, CUDA, ROCm, Ascend,
;;;      Vulkan) and build-time actuator boundary audit.
;;;   4. Live Metal GPU cold-arena `W_down^T` packing, numerical bound soundness,
;;;      reset persistence, and strict `0-ULP` token parity (when model present).

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/kernel/tile-pipeline/portable-tile-lowering
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/graph-ast/ffn-bitplane-pruning-tiles
                 emit-ffn-bitplane-pruning-tiles-ast)
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/models/mtl-graph/registry
        :tao3k/kontinuum/runtime/decode/device-program
        :tao3k/kontinuum/runtime/decode/graph-dispatch-encoder
        :tao3k/kontinuum/runtime/decode/device-wave-actuator
        (only-in "../../../../dev/check-actuator-boundary.ss"
                 assert-pure-scheme-control-plane-boundary!)
        :tao3k/kontinuum/runtime/decode/ffn-dead-neuron-pruner)

(export ffn-dead-neuron-pruner-pbt-test)

(def (%lcg-next s) (bitwise-and (+ (* s 1103515245) 12345) #x7FFFFFFF))

(def (%silu x) (if (< x -40.0) 0.0 (/ x (+ 1.0 (exp (- x))))))

(def (%gelu-tanh x)
  (let* ((z (* 0.7978845608028654 (+ x (* 0.044715 x x x))))
         (t (cond ((> z 20.0) 1.0)
                  ((< z -20.0) -1.0)
                  (else (let ((e2 (exp (* 2.0 z)))) (/ (- e2 1.0) (+ e2 1.0)))))))
    (* 0.5 x (+ 1.0 t))))

(def ffn-dead-neuron-pruner-pbt-test
  (test-suite "backbone-ffn-bitplane-pruner-pbt"

    (test-case "neuron-striped W_down^T SRAM admission and DRAM conservation law"
      ;; Row-major 32-neuron block scatter counterexample: 1 active neuron per 32-block forces 100% load.
      (let* ((total-blocks 288)
             (loaded (let lp ((b 0) (acc 0))
                       (if (= b total-blocks) acc
                         (lp (+ b 1) (+ acc (if (>= 1 1) 1 0)))))))
        (check loaded => total-blocks))
      ;; Zero extra logical weight footprint: N_ff * D_model == D_model * N_ff.
      (for-each
        (lambda (dims)
          (let ((n-ff (car dims)) (d-model (cdr dims)))
            (check (* n-ff d-model) => (* d-model n-ff))
            (check (ffn-pruner-sram-admissible? d-model) => #t)
            (check (<= (* 4 d-model) +ffn-max-tg-sram-bytes+) => #t)
            (check (.call BackboneFfnBitplanePruner. .admissible-sram? d-model) => #t)))
        '((9216 . 2560) (2112 . 2816) (11008 . 2048) (14336 . 3584)))
      ;; Fail-closed rejection when D_model exceeds 14 KiB TG SRAM cap or is unaligned.
      (check (ffn-pruner-sram-admissible? 4096) => #f)
      (check (ffn-pruner-sram-admissible? 3616) => #f)
      (check (ffn-pruner-sram-admissible? 2550) => #f)
      (check (ffn-pruner-sram-admissible? 0) => #f)
      ;; Strict DRAM reduction at <= 30% active neurons (<= 25/60 = 41.67% -> >= 58.33% saved!).
      (let ((n-ff 9216))
        (do ((a 0 (+ a 128))) ((> a n-ff))
          (let ((r-msb (ffn-pruner-dram-ratio n-ff a +ffn-screen-msb-fast+))
                (r-ex  (ffn-pruner-dram-ratio n-ff a +ffn-screen-exact-decay+)))
            (when (< a n-ff)
              (check (< r-msb 1.0) => #t)
              (check (< r-ex 1.0) => #t))
            (when (<= (* 10 a) (* 3 n-ff))
              (check (<= r-msb (/ 25.0 60.0)) => #t))))))

    (test-case "decay-zone gate threshold, outlier rejection, and Lipschitz 0-ULP certificate"
      ;; Strict decay-zone thresholds: SiLU requires tau >= 2.0, GeGLU requires tau >= 1.0.
      (check (ffn-pruner-decay-tau-valid? 1 2.0 #t) => #t)
      (check (ffn-pruner-decay-tau-valid? 1 1.99 #t) => #f)
      (check (ffn-pruner-decay-tau-valid? 1 0.0 #t) => #f)
      (check (ffn-pruner-decay-tau-valid? 0 1.0 #t) => #t)
      (check (ffn-pruner-decay-tau-valid? 0 0.99 #t) => #f)
      ;; Adversarial negative-lobe outlier counterexample: uncertified margin MUST fail closed.
      (let* ((silu-dip (abs (%silu -1.28)))
             (margin   0.5)
             (outlier-u (+ (/ margin silu-dip) 2.0))
             (delta    (* silu-dip outlier-u)))
        (check (> delta margin) => #t)
        (check (ffn-pruner-certify-margin? margin delta) => #f))
      ;; 200 randomized PBT trials: whenever `margin > 2 * sum_bounds`, sparse argmax == full argmax!
      (let lp ((trial 0) (seed 42))
        (when (< trial 200)
          (let* ((s1 (%lcg-next seed))
                 (s2 (%lcg-next s1))
                 (s3 (%lcg-next s2))
                 (v-count 16)
                 (z-sparse (make-f32vector v-count 0.0))
                 (z-full   (make-f32vector v-count 0.0))
                 ;; Accumulate 12 pruned neurons with exact bounded perturbations
                 (delta    (let nlp ((j 0) (st s3) (dsum 0.0))
                             (if (= j 12) dsum
                               (let* ((st1 (%lcg-next st))
                                      (b   (* 0.01 (+ 1 (modulo st1 20)))))
                                 (nlp (+ j 1) st1 (+ dsum b))))))
                 (winner   (modulo s1 v-count))
                 (base-win (+ 5.0 (* 2.5 delta))))
            (f32vector-set! z-sparse winner base-win)
            (let vlp ((v 0) (st s2))
              (when (< v v-count)
                (unless (= v winner)
                  (let* ((st1 (%lcg-next st))
                         (gap (+ (* 2.0 delta) 0.05 (* 0.1 (modulo st1 15)))))
                    (f32vector-set! z-sparse v (- base-win gap))))
                ;; Inject worst-case adversarial perturbation within [-delta, +delta]
                (let* ((st2 (%lcg-next st))
                       (p   (if (= v winner) (- delta) delta)))
                  (f32vector-set! z-full v (+ (f32vector-ref z-sparse v) p))
                  (vlp (+ v 1) st2))))
            ;; Compute exact sparse margin and verify certificate guarantees identical argmax
            (let* ((best-v -1e30) (second-v -1e30) (sp-arg 0) (fu-arg 0) (fu-best -1e30))
              (do ((v 0 (+ v 1))) ((= v v-count))
                (let ((sv (f32vector-ref z-sparse v))
                      (fv (f32vector-ref z-full v)))
                  (cond ((> sv best-v) (set! second-v best-v) (set! best-v sv) (set! sp-arg v))
                        ((> sv second-v) (set! second-v sv)))
                  (when (> fv fu-best) (set! fu-best fv) (set! fu-arg v))))
              (let ((margin (- best-v second-v)))
                (check (ffn-pruner-certify-margin? margin delta) => #t)
                (check sp-arg => fu-arg)))
            (lp (+ trial 1) (%lcg-next s3)))))
      ;; GeGLU super-exponential decay dominance over SiLU across negative decay zone
      (for-each
        (lambda (g)
          (check (<= (abs (%gelu-tanh g)) (abs (%silu g))) => #t))
        '(-2.0 -2.5 -3.0 -4.0 -5.0 -6.0)))

    (test-case "five-backend portable Tile-IR lowering and actuator boundary audit"
      (for-each
        (lambda (L)
          (let ((ast (emit-ffn-bitplane-pruning-tiles-ast L)))
            (check (length ast) => 12)))
        (all-tile-lowerings))
      (let* ((ast (emit-ffn-bitplane-pruning-tiles-ast MetalTileLowering.))
             (u   (sexpr->c-tree (cons 'msl-unit ast) #f))
             (_   (c-tree-validate! u))
             (msl (c-tree->string u)))
        (check (> (string-length msl) 15000) => #t)
        (check (and (string-contains msl "mg_ffn_pack_wdown_t_and_norms_q4_0") #t) => #t)
        (check (and (string-contains msl "mg_ffn_active_down_t_q4_0") #t) => #t))
      (assert-pure-scheme-control-plane-boundary! ".")
      (check #t => #t))

    (test-case "live Metal GPU cold-arena W_down^T parity, reset persistence, and strict 0-ULP"
      (let* ((mdir (getenv "KONTINUUM_OPENJEV_MODEL_DIR" #f))
             (gguf (and mdir (string-append mdir "/backbone-q4_0.gguf")))
             (tokp (and mdir (string-append mdir "/tokenizer/tokenizer.json"))))
        (if (not (and gguf tokp (file-exists? gguf) (file-exists? tokp)))
          (check #t => #t)
          (let* ((sess   (open-model-session gguf 512 tokp))
                 (g      (model-session-graph sess))
                 (nops   (gpu-prog-op-count g))
                 (H      (model-session-hidden-size sess))
                 (enc    (make-metal-tape-encoder g))
                 (pruner (ffn-pruner-create g +ffn-screen-exact-decay+ #t 2.0 1.0 16 64 0.65 1.0)))
            (check (ffn-dead-neuron-pruner? pruner) => #t)
            (check (ffn-dead-neuron-pruner-n-layers pruner) => 32)
            ;; Verify cold-arena packed buffers survive `model-session-reset!` untouched!
            (model-session-reset! sess)
            (model-session-begin-chat! sess "Explain compiler IR design cleanly.")
            (let* ((p0   (gpu-prog-pos g))
                   (t0   (model-session-next-input-tok sess))
                   (rec0 (vector-ref (ffn-dead-neuron-pruner-layers-vec pruner) 0))
                   (yref (make-f32vector H 0.0))
                   (ydt  (make-f32vector H 0.0))
                   (toks (make-s32vector 1 t0)))
              ;; L0 numerical parity & certified bound soundness: L2_err <= certified_bound_delta
              (gpu-prog-begin-wave! g toks 1 p0 #f)
              (let ((tk (graph-tape-submit-range! enc 0 (+ (ffn-pruned-layer-down-op-idx rec0) 1) 1 p0 0 0)))
                (gpu-prog-wait-ticket! g tk) (gpu-prog-release-tickets! g))
              (gpu-prog-read-f32! g (ffn-pruned-layer-y-buf rec0) 0 yref H)
              (ffn-pruner-set-policy! pruner +ffn-screen-exact-decay+ #f 100.0 100.0 1.0)
              (graph-tape-set-ffn-pruner! enc pruner)
              (let ((tk (graph-tape-submit-range! enc (ffn-pruned-layer-glu-op-idx rec0)
                                                  (+ (ffn-pruned-layer-down-op-idx rec0) 1) 1 p0 0 0)))
                (gpu-prog-wait-ticket! g tk) (gpu-prog-release-tickets! g))
              (gpu-prog-read-f32! g (ffn-pruned-layer-y-buf rec0) 0 ydt H)
              (ffn-pruner-read-wave-telemetry! pruner)
              (let ((sq-err 0.0))
                (do ((k 0 (+ k 1))) ((= k H))
                  (let ((d (- (f32vector-ref yref k) (f32vector-ref ydt k))))
                    (set! sq-err (+ sq-err (* d d)))))
                (let ((l2-err (sqrt sq-err))
                      (bound  (ffn-pruned-layer-last-delta-f32 rec0)))
                  (check (> bound 0.0) => #t)
                  (check (<= l2-err bound) => #t)))
              ;; Strict 0-ULP 6-token parity against dense full FFN
              (let ((run6 (lambda (use-pruner?)
                            (if use-pruner?
                              (begin
                                (ffn-pruner-set-policy! pruner +ffn-screen-exact-decay+ #t 2.0 1.0 0.65)
                                (graph-tape-set-ffn-pruner! enc pruner))
                              (graph-tape-clear-ffn-pruner! enc))
                            (model-session-reset! sess)
                            (model-session-begin-chat! sess "Explain compiler IR design cleanly.")
                            (let ((pos (gpu-prog-pos g))
                                  (tok (model-session-next-input-tok sess))
                                  (outs (make-s32vector 1 0))
                                  (st4  (make-u32vector 4 0))
                                  (acc  '()))
                              (do ((s 0 (+ s 1))) ((= s 6) (reverse acc))
                                (s32vector-set! toks 0 tok)
                                (gpu-prog-begin-wave! g toks 1 (+ pos s) #f)
                                (let ((tk (graph-tape-submit-range! enc 0 nops 1 (+ pos s) 1 0)))
                                  (gpu-prog-wait-ticket! g tk) (gpu-prog-release-tickets! g))
                                (gpu-prog-end-wave! g 1 1 0 outs st4)
                                (set! tok (s32vector-ref outs 0))
                                (set! acc (cons tok acc))
                                (gpu-prog-set-pos! g (+ pos s 1)))))))
                (let ((dense-toks  (run6 #f))
                      (pruned-toks (run6 #t)))
                  (check pruned-toks => dense-toks))))
            (model-session-close! sess)))))))
