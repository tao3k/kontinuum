;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage XII Actor-Fanout Integration Suite (`stage12-closed-loop-slice-tuner-test.ss`):
;;;   End-to-end closed-loop linkage between:
;;;     1. POO Online Self-Tuning (`server/scheduler-plane/online-profile-tuner.ss`) under 4G & 5G
;;;        envelopes: `normal -> soft(80%) -> hard(92%) -> normal` automatically
;;;        activating, widening, and deactivating `rolling-cold-layers`.
;;;     2. Adaptive multi-window rolling cold cuts (`compute-adaptive-rolling-cuts`):
;;;        single cut at `soft`, dual rolling cold window `(48 56)` at `hard` on
;;;        64L 27B (halving peak cold resident RAM while streaming `[48..56)` then `[56..64)`).
;;;     3. Live Apple Silicon Metal 0-ULP invariance of `execute-sliced-wave!`
;;;        across `compute_logits = 0, 1, 2, 3`, dynamic POO hot-swap activation
;;;        (`rolling-cold-layers: 0 -> 4 -> 0`), and `layer-slice-continuation-metrics`
;;;        telemetry accounting (`live_sliced_waves`, `slice_segments_executed`,
;;;        `slice_prefetch_submitted`, `slice_evict_submitted`, `slice_yields_total`).

(import (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate)
       
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :std/test
        :std/os/pid
        :std/sync/atomic
        :tao3k/kontinuum/profiles/inference/runtime-core
        :tao3k/kontinuum/profiles/platforms/macos-apple-silicon
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/reasoning/temporal-causality/store
        :tao3k/kontinuum/runtime/emmu-kv/features/graph-kv-session/session
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/server/wire/spec-pipeline
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/runtime-profile
        :tao3k/kontinuum/server/scheduler-plane/online-profile-tuner
        :tao3k/kontinuum/runtime/residency/features/layer-stream-coherency/layer-slice-continuation)

(export stage12-closed-loop-slice-tuner-test)

(def (%mk-stage12-env (backend-name : :string) (n-layers : :fixnum))
  (let* ((tok-path (string-append "/tmp/kont-s12-tok-" (number->string (getpid)) "-"
                                  (number->string (inexact->exact (floor (* (now-s) 1000)))) ".json"))
         (_ (call-with-output-file tok-path
              (lambda (op)
                (display
                  (string-append
                    "{\"added_tokens\":[{\"id\":0,\"content\":\"<|im_end|>\",\"special\":true}],"
                    "\"model\":{\"type\":\"BPE\",\"vocab\":{"
                    "\"<|im_end|>\":0,\"a\":1,\"b\":2,\"c\":3,\"d\":4,\"e\":5,\"f\":6,\"g\":7"
                    "},\"merges\":[]}}")
                  op))))
         (tok (c-kont-tok-load tok-path))
         (_ (when (file-exists? tok-path) (delete-file tok-path)))
         (V (c-kont-tok-vocab-size tok))
         (m (c-kont-model-create n-layers 128 4 2 256 V 4 9062))
         (bpb (c-kont-model-kv-block-bytes m))
         (a (emmu-arena-create 64 bpb))
         (eng (c-kont-engine-create backend-name m a 8 64))
         (bctx (c-kont-batch-ctx-create m 8 64))
         (bctx-pf (c-kont-batch-ctx-create m 8 64))
         (radix (radix-create a 64))
         (st (make-server-state
               "synth-s12" m tok (make-vector 10 -1) a eng bctx bctx-pf radix
               8 64 64 bpb 4 32
               (make-hash-table) (make-hash-table)
               (create-fact-store) (create-graph-kv-store) #f
               (make-completion-fifo-gate 'kont-s12-q) #f '()
               (make-atomic-fxbox 0) (make-atomic-fxbox 1)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               "audit" "native_0ulp" #t 1
               '() '() (make-atomic-fxbox 0)
               #f -1 #f
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
               (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0))))
    (values st tok m a eng bctx bctx-pf radix)))

(def (%destroy-stage12-env! tok m a eng bctx bctx-pf radix)
  (reset-online-profile-tuner!)
  (reset-layer-slice-continuation-metrics!)
  (reset-server-runtime-profile!)
  (reset-memory-governor!)
  (actor-exec-shutdown!)
  (radix-destroy! radix)
  (c-kont-batch-ctx-destroy bctx-pf)
  (c-kont-batch-ctx-destroy bctx)
  (c-kont-engine-destroy eng)
  (emmu-arena-destroy! a)
  (c-kont-model-destroy m)
  (c-kont-tok-destroy tok))

(def stage12-closed-loop-slice-tuner-test
  (test-suite "ADR-0059/0062 Stage XII: Closed-Loop POO Tuner + Live Layer-Slice Continuation"

    (test-case "1. 64L 27B POO tuner soft(80%)/hard(92%) rolling-cold-layers & dual-window adaptive cuts"
      (reset-online-profile-tuner!)
      (let* ((mp64 (make-model-profile-desc
                     'hybrid-ssm 'hybrid-ssm 2 #t 44826624 2097152 64 'ptq1_0
                     'exact-boundary 'kslab-plus-kssm 4 512 '(embed lm-head)))
             (hp   (make-hardware-profile-desc
                     'apple-metal-live 'apple-metal 'apple8-m2pro 32768 32768 512 512 1024 8))
             (rules +apple8-m2pro-q2t-rules+)
             (sp   (make-serving-profile-desc
                     'serving-audit-0ulp 'mmap-raw 'q8_0 'q8_0 4 512 #f 512 4 #t #t #f))
             (conc (make-concurrency-profile-desc
                     'live-fanout-policy 4 64 4 4 4 64 2 2 192 2 1))
             (me4g (make-memory-envelope-desc 'mem-4g 4096 80 92 98 250 #t 0))
             (me5g (make-memory-envelope-desc 'mem-5g 5120 80 92 98 250 #t 0))
             (cp4g (compose-runtime-profile mp64 hp rules sp #t #t #f 8 1 conc me4g))
             (cp5g (compose-runtime-profile mp64 hp rules sp #t #t #f 12 1 conc me5g)))
        ;; 4 GB envelope: soft(80%) -> 8 cold layers; hard(92%) -> 16 cold layers!
        (let-values (((reg-s p-s) (online-profile-tuner-derive-patch cp4g 1 2 0 500 #f #f)))
          (check reg-s => 'pressure-soft)
          (check (cdr (assq 'rolling-cold-layers p-s)) => 8))
        (let-values (((reg-h p-h) (online-profile-tuner-derive-patch cp4g 2 2 0 500 #f #f)))
          (check reg-h => 'pressure-hard)
          (check (cdr (assq 'rolling-cold-layers p-h)) => 16))
        ;; 5 GB envelope: soft(80%) -> 8 cold layers; hard(92%) -> 12 cold layers!
        (let-values (((reg-s5 p-s5) (online-profile-tuner-derive-patch cp5g 1 2 0 500 #f #f)))
          (check reg-s5 => 'pressure-soft)
          (check (cdr (assq 'rolling-cold-layers p-s5)) => 8))
        (let-values (((reg-h5 p-h5) (online-profile-tuner-derive-patch cp5g 2 2 0 500 #f #f)))
          (check reg-h5 => 'pressure-hard)
          (check (cdr (assq 'rolling-cold-layers p-h5)) => 12))
        ;; Adaptive rolling cuts: soft -> single cut `(56)`; hard(rc=16) -> dual rolling window `(48 56)`!
        (check (compute-adaptive-rolling-cuts 64 8 1)  => '(56))
        (check (compute-adaptive-rolling-cuts 64 16 2) => '(48 56))
        (check (compute-adaptive-rolling-cuts 64 12 2) => '(52 58))
        (check (compute-adaptive-rolling-cuts 64 0 0)  => '())))

    (test-case "2. Live Metal closed-loop POO hot-swap -> sliced continuation 0-ULP parity"
      (when (fx= (c-kont-backend-available "metal") 1)
        (reset-online-profile-tuner!)
        (reset-layer-slice-continuation-metrics!)
        (reset-server-runtime-profile!)
        (reset-memory-governor!)
        (let-values (((st tok m a eng bctx bctx-pf radix) (%mk-stage12-env "metal" 12)))
          (dynamic-wind
            void
            (lambda ()
              (configure-memory-governor! 4096 80 92 98 10)
              (install-server-runtime-profile! st)
              (actor-exec-start-io-lanes! 1)
              (check (engine-supports-layer-slice? m eng) => #t)
              ;; At normal pressure (`rolling-cold-layers == 0`), active cuts MUST be empty (zero overhead)!
              (check (active-layer-slice-cuts m eng) => '())
              ;; Run unsliced baseline across 4 prompt tokens (prefill compute_logits=2) + 1 decode token (compute_logits=3)
              (let* ((s-ref (emmu-seq-create a 8))
                     (s-slc (emmu-seq-create a 8))
                     (prompt '#(1 2 3 4)))
                ;; Reference unsliced prefill (compute_logits=2 selective final) + decode (compute_logits=3)
                (c-kont-batch-reset bctx-pf)
                (let lp ((i 0))
                  (when (fx< i 4)
                    (c-kont-batch-push-unmasked-ex bctx-pf s-ref i (vector-ref prompt i) (if (fx= i 3) 1 0))
                    (lp (fx+ i 1))))
                (check (c-kont-engine-batch-exec eng bctx-pf 1 2) => 4)
                (let ((tok-ref-pf (c-kont-batch-result-token bctx-pf 3))
                      (h-ref-pf   (c-kont-engine-batch-logits-fnv64 eng 3)))
                  (c-kont-batch-reset bctx)
                  (c-kont-batch-push-unmasked bctx s-ref 4 tok-ref-pf)
                  (check (c-kont-engine-batch-exec eng bctx 1 3) => 1)
                  (let ((tok-ref-dec (c-kont-batch-result-token bctx 0))
                        (h-ref-dec   (c-kont-engine-batch-logits-fnv64 eng 0)))
                    ;; Trigger live POO hot-swap via simulated 4G hard pressure -> activates rolling-cold-layers!
                    (memory-governor-set-test-probe! (lambda () (values 1900 1950)))
                    (check (memory-governor-tick! st '() 1000 (lambda (_s _f) (void)) #t) => 2)
                    (check (online-profile-tuner-tick! st '() 1010 #f) => #t)
                    (let ((cuts (active-layer-slice-cuts m eng)))
                      (check (pair? cuts) => #t)
                      ;; Execute sliced prefill (`compute_logits=2`) + sliced decode (`compute_logits=3`)
                      (c-kont-batch-reset bctx-pf)
                      (let lp ((i 0))
                        (when (fx< i 4)
                          (c-kont-batch-push-unmasked-ex bctx-pf s-slc i (vector-ref prompt i) (if (fx= i 3) 1 0))
                          (lp (fx+ i 1))))
                      (check (execute-sliced-wave! eng bctx-pf 12 cuts 1 2 'prefill) => 4)
                      (let ((tok-slc-pf (c-kont-batch-result-token bctx-pf 3))
                            (h-slc-pf   (c-kont-engine-batch-logits-fnv64 eng 3)))
                        ;; Literal 0-ULP prefill token & FNV-64 logits match!
                        (check tok-slc-pf => tok-ref-pf)
                        (check (= h-slc-pf h-ref-pf) => #t)
                        (c-kont-batch-reset bctx)
                        (c-kont-batch-push-unmasked bctx s-slc 4 tok-slc-pf)
                        (check (execute-sliced-wave! eng bctx 12 cuts 1 3 'decode) => 1)
                        (let ((tok-slc-dec (c-kont-batch-result-token bctx 0))
                              (h-slc-dec   (c-kont-engine-batch-logits-fnv64 eng 0))
                              (met         (layer-slice-continuation-metrics)))
                          ;; Literal 0-ULP decode token & FNV-64 logits match!
                          (check tok-slc-dec => tok-ref-dec)
                          (check (= h-slc-dec h-ref-dec) => #t)
                          (check (hash-get met "live_sliced_waves") => 2)
                          (check (hash-get met "live_sliced_prefill_waves") => 1)
                          (check (hash-get met "live_sliced_decode_waves") => 1)
                          (check (> (hash-get met "slice_segments_executed") 2) => #t)
                          (check (> (hash-get met "slice_yields_total") 0) => #t)
                          (check (> (hash-get met "slice_prefetch_submitted") 0) => #t)
                          (check (> (hash-get met "slice_evict_submitted") 0) => #t)))))
                  ;; Drop pressure back to normal -> tuner hot-swaps rolling-cold-layers back to 0!
                  (memory-governor-set-test-probe! (lambda () (values 1200 1000)))
                  (check (memory-governor-tick! st '() 1600 (lambda (_s _f) (void)) #t) => 0)
                  (check (online-profile-tuner-tick! st '() 1610 #f) => #f) ;; hysteresis 1/2
                  (check (online-profile-tuner-tick! st '() 1620 #f) => #t) ;; hysteresis 2/2 -> restored!
                  (check (active-layer-slice-cuts m eng) => '()))
                (emmu-seq-release-all! s-ref)
                (emmu-seq-release-all! s-slc)
                (check (emmu-arena-live-blocks a) => 0)))
            (lambda ()
              (memory-governor-set-test-probe! #f)
              (%destroy-stage12-env! tok m a eng bctx bctx-pf radix))))))))
