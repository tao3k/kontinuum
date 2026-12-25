;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF + Attack-Replay + Boundary + 8-Thread Concurrency Oracle
;;; binding `dev/proofs/quint/mla_moe_config_and_compression_safety_spec.qnt` to
;;; REAL `models/mla-moe/objects.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json json->alist)
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/models/mla-moe/types
        :tao3k/kontinuum/models/mla-moe/objects)

(include "itf-harness.ss")

(def (itf-int x) (jint x))
(def (jstr st key) (let ((v (jref st key))) (if (string? v) v "")))

(def (raises? thunk)
  (with-catch (lambda (_e) #t) (lambda () (thunk) #f)))

(def (replay-one-itf-trace! path)
  (let* ((doc (call-with-input-string (read-file-string path) read-json)))
    (if (equal? (jstr doc "schema") "leanpoo.attack-trace.v1")
      (run-attack-doc! doc)
      (let ((states (jlist (jref doc "states"))))
        (assert-true! 'non-empty-states (and (list? states) (pair? states)))
        (for-each
          (lambda (st)
            (let* ((rank (itf-int (jref st "kvLoraRank")))
                   (rope (itf-int (jref st "qkRopeDim")))
                   (topk (itf-int (jref st "sparseTopkBlocks")))
                   (e    (itf-int (jref st "routedExperts")))
                   (k    (itf-int (jref st "expertsPerTok")))
                   (sb   (itf-int (jref st "slotBytes")))
                   (cx   (itf-int (jref st "compressionX100")))
                   (unsafe? (eq? (jref st "unsafeConfig") #t))
                   (mcfg (build-mla-attention-config rank 128 rope 128 topk))
                   (scfg (build-sparse-moe-config e k 2048 2048 'sigmoid-bias))
                   (ldim (mla-latent-dim mcfg))
                   (f16b (mla-latent-slot-bytes ldim 'f16))
                   (q8b  (mla-latent-slot-bytes ldim 'q8_0))
                   (rat  (mla-compression-ratio-x100 64 128 ldim)))
              (assert-eq! 'itf-not-unsafe unsafe? #f)
              (assert-eq! 'itf-ldim ldim (fx+ rank rope))
              (assert-true! 'itf-slot-matches (or (fx= sb f16b) (fx= sb q8b)))
              (assert-eq! 'itf-ratio rat cx)
              (assert-eq! 'itf-moe-e (sparse-moe-config-n-routed-experts scfg) e)
              (assert-eq! 'itf-moe-k (sparse-moe-config-n-experts-per-tok scfg) k)))
          states)))))

(def (run-boundary-probes!)
  ;; 1. POO prototype slots
  (assert-eq! 'mla-spec-kind (.@ MLASpec. attention-kind) 'mla)
  (assert-eq! 'sparse-mla-kind (.@ SparseMLASpec. attention-kind) 'sparse-mla)
  (assert-eq! 'moe-routing (.@ SparseMoESpec. moe-routing-kind) 'sigmoid-bias)
  (assert-eq! 'mla-moe-family (.@ MLAMoESpec. family) 'mla-moe)
  (assert-eq! 's-mla-moe-family (.@ SparseMLAMoESpec. family) 'mla-moe)
  (assert-eq! 'gqa-moe-qk (.@ GQASparseMoESpec. has-qk-norm?) #t)

  ;; 2. build-mla-attention-config valid & fail-closed rejections
  (let ((c-dense  (build-mla-attention-config 512 128 64 128 0))
        (c-sparse (build-mla-attention-config 512 128 64 128 8)))
    (assert-eq! 'ldim-576 (mla-latent-dim c-dense) 576)
    (assert-eq! 'topk-8 (mla-attention-config-sparse-topk-blocks c-sparse) 8))
  (assert-true! 'mla-zero-rank-rejects (raises? (lambda () (build-mla-attention-config 0 128 64 128 0))))
  (assert-true! 'mla-zero-nope-rejects (raises? (lambda () (build-mla-attention-config 512 0 64 128 0))))
  (assert-true! 'mla-odd-rope-rejects  (raises? (lambda () (build-mla-attention-config 512 128 63 128 0))))
  (assert-true! 'mla-zero-v-rejects    (raises? (lambda () (build-mla-attention-config 512 128 64 0 0))))
  (assert-true! 'mla-topk-neg-rejects  (raises? (lambda () (build-mla-attention-config 512 128 64 128 -1))))
  (assert-true! 'mla-topk-1-rejects
                (with-catch
                  (lambda (e)
                    (let ((msg (error-message e)))
                      (and (string? msg) (string-contains msg ">= 2") #t)))
                  (lambda () (build-mla-attention-config 512 128 64 128 1) #f)))
  ;; Manually constructed invalid struct fails closed in mla-latent-dim
  (assert-eq! 'mla-bad-struct-ldim (mla-latent-dim (make-mla-attention-config 0 128 64 128 0)) 0)
  (assert-eq! 'mla-bad-rope-ldim   (mla-latent-dim (make-mla-attention-config 512 128 -4 128 0)) 0)

  ;; 3. build-sparse-moe-config valid & fail-closed rejections
  (let ((m-sm (build-sparse-moe-config 64 8 2048 0 'softmax))
        (m-sb (build-sparse-moe-config 256 8 2048 2048 'sigmoid-bias)))
    (assert-eq! 'moe-sm-kind (sparse-moe-config-routing-kind m-sm) 'softmax)
    (assert-eq! 'moe-sb-norm (sparse-moe-config-norm-topk-prob? m-sb) #t))
  (assert-true! 'moe-zero-e-rejects    (raises? (lambda () (build-sparse-moe-config 0 1 2048 0 'softmax))))
  (assert-true! 'moe-zero-k-rejects    (raises? (lambda () (build-sparse-moe-config 8 0 2048 0 'softmax))))
  (assert-true! 'moe-k-gt-e-rejects    (raises? (lambda () (build-sparse-moe-config 8 9 2048 0 'softmax))))
  (assert-true! 'moe-zero-ffn-rejects  (raises? (lambda () (build-sparse-moe-config 8 2 0 0 'softmax))))
  (assert-true! 'moe-neg-shared-rejects (raises? (lambda () (build-sparse-moe-config 8 2 2048 -1 'softmax))))
  (assert-true! 'moe-bad-kind-rejects  (raises? (lambda () (build-sparse-moe-config 8 2 2048 0 'bogus))))

  ;; 4. Strict mla-latent-slot-bytes & positive mla-compression-ratio-x100
  (assert-eq! 'slot-zero-dim (mla-latent-slot-bytes 0 'f16) 0)
  (assert-eq! 'slot-neg-dim  (mla-latent-slot-bytes -32 'f16) 0)
  (assert-eq! 'slot-q8-576   (mla-latent-slot-bytes 576 'q8_0) 612)
  (assert-eq! 'slot-q8-unaligned (mla-latent-slot-bytes 570 'q8_0) 0)
  (assert-eq! 'slot-f32-576  (mla-latent-slot-bytes 576 'f32) 2304)
  (assert-eq! 'slot-f16-576  (mla-latent-slot-bytes 576 'f16) 1152)
  (assert-eq! 'slot-bf16-576 (mla-latent-slot-bytes 576 'bf16) 1152)
  ;; Hardened: unknown dtype fails closed to 0 (NO silent FP16 fallback!)
  (assert-eq! 'slot-unknown-dtype-zero (mla-latent-slot-bytes 576 'int4) 0)
  (assert-eq! 'slot-bogus-dtype-zero   (mla-latent-slot-bytes 576 'garbage) 0)
  ;; Hardened: compression ratio fails closed to 0 on any non-positive dim
  (assert-eq! 'ratio-valid (mla-compression-ratio-x100 64 128 576) 2844)
  (assert-eq! 'ratio-zero-lat (mla-compression-ratio-x100 64 128 0) 0)
  (assert-eq! 'ratio-neg-heads (mla-compression-ratio-x100 -64 128 576) 0)
  (assert-eq! 'ratio-neg-hdim  (mla-compression-ratio-x100 64 -128 576) 0)
  (assert-eq! 'ratio-double-neg (mla-compression-ratio-x100 -64 -128 576) 0)
  (emit-refute-probe! "boundary" "mla-moe-config-and-compression-safety:strict-dtype-slot-bytes-compression-and-geometry"))

(def (run-concurrency-probes!)
  (let ((threads
         (let lp ((i 0) (acc '()))
           (if (fx>= i 8)
             acc
             (lp (fx+ i 1)
                 (cons
                   (spawn
                     (lambda ()
                       (let jlp ((j 0))
                         (when (fx< j 50)
                           (let* ((mc (build-mla-attention-config 512 128 64 128 (if (fx= (fxand j 1) 0) 0 8)))
                                  (sc (build-sparse-moe-config 64 8 2048 2048 'sigmoid-bias))
                                  (ld (mla-latent-dim mc)))
                             (assert-eq! 'conc-ld ld 576)
                             (assert-eq! 'conc-q8 (mla-latent-slot-bytes ld 'q8_0) 612)
                             (assert-eq! 'conc-unk (mla-latent-slot-bytes ld 'unknown) 0)
                             (assert-eq! 'conc-rat (mla-compression-ratio-x100 64 128 ld) 2844)
                             (assert-eq! 'conc-neg (mla-compression-ratio-x100 -4 128 ld) 0)
                             (assert-eq! 'conc-k (sparse-moe-config-n-experts-per-tok sc) 8))
                           (jlp (fx+ j 1))))))
                   acc))))))
    (for-each thread-join! threads))
  (emit-refute-probe! "concurrency" "mla-moe-config-and-compression-safety:concurrent-8thread-mla-moe-config-storm"))

(def (run-attack-doc! doc)
  (let ((steps (jlist (jref doc "steps"))))
    (for-each
      (lambda (step)
        (let* ((st (jref step "state"))
               (cx (itf-int (jref st "compressionX100")))
               (unsafe? (eq? (jref st "unsafeConfig") #t)))
          (when (or unsafe? (fx<= cx 0))
            (let ((unk-b (mla-latent-slot-bytes 576 'unknown_dtype))
                  (neg-r (mla-compression-ratio-x100 -64 128 576))
                  (bad-k (raises? (lambda () (build-mla-attention-config 512 128 64 128 1)))))
              (when (and (fx= unk-b 0) (fx= neg-r 0) bad-k)
                (emit-refute-probe! "backward-refute" "mla-moe-config-and-compression-safety:attack:unknown-dtype-or-negative-compression-bypass")
                (displayln "CONFORMANCE-ATTACK-REJECTED cx=" cx)
                (exit 1))))))
      steps)
    (displayln "CONFORMANCE-ATTACK-UNEXPECTED-ACCEPT")
    (exit 0)))

(def (run-attack-trace! path)
  (run-attack-doc! (call-with-input-string (read-file-string path) read-json)))

(def (main . args)
  (cond
   ((and (pair? args) (equal? (car args) "--attack-trace") (pair? (cdr args)))
    (run-attack-trace! (cadr args)))
   ((and (pair? args) (equal? (car args) "--batch-traces") (pair? (cdr args)))
    (for-each replay-one-itf-trace! (cdr args))
    (run-boundary-probes!)
    (run-concurrency-probes!)
    (displayln "CONFORMANCE-OK"))
   ((pair? args)
    (for-each replay-one-itf-trace! args)
    (run-boundary-probes!)
    (run-concurrency-probes!)
    (displayln "CONFORMANCE-OK"))
   (else
    (displayln "Usage: gxi mla-moe-config-and-compression-safety-itf-conformance.ss <trace.itf.json>")
    (exit 2))))
