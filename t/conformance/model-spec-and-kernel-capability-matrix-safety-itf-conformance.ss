;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Executable ITF differential conformance oracle bridging Quint specification
;;; `dev/proofs/quint/model_spec_and_kernel_capability_matrix_safety_spec.qnt`
;;; and Lean `BackwardSearch` attack trace
;;; `dev/proofs/attacks/model-spec-and-kernel-capability-matrix-safety-attack.json`
;;; directly to REAL production modules:
;;;   - `models/spec/objects.ss`
;;;   - `profiles/inference/kernel-capability-matrix.ss`

(import :std/sync/atomic
        (only-in :std/encoding/json/util read-json json->alist)
        :std/misc/ports
        (only-in :clan/poo/object .o .@ .call .mix)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-join!)
        :tao3k/kontinuum/models/spec/types
        :tao3k/kontinuum/models/spec/objects
        :tao3k/kontinuum/profiles/inference/kernel-capability-matrix)

(include "itf-harness.ss")

(def (assert-false! lbl v) (assert-true! lbl (not v)))

(def (jstr st key)
  (let ((v (jref st key)))
    (if (string? v) v "")))

(def (replay-backward-attack-trace! root)
  (let ((steps (jlist (jref root "steps")))
        (downgrades 0))
    (for-each
      (lambda (step)
        (let* ((st      (jref step "state"))
               (c-down  (jint (jref st "auditDowngrades")))
               (route   (resolve-kernel-capability AppleM2ProCapabilityMatrix. 'bf16 'fast-b1-gemv 'audit)))
          (unless (and (.@ route audit-0ulp?)
                       (eq? (.@ route op) 'tiled-amx))
            (set! downgrades (fx+ downgrades 1)))
          (assert-eq! 'attack-audit-zero-downgrade downgrades c-down)))
      steps)))

(def (replay-itf-trace! path)
  (let* ((raw  (read-file-string path))
         (root (json->alist (call-with-input-string raw read-json)))
         (sch  (let ((p (assoc "schema" root))) (and p (cdr p)))))
    (if (equal? sch "leanpoo.attack-trace.v1")
      (replay-backward-attack-trace! root)
      (let ((cfg      (model-spec->config TransformerSpec.))
            (aud-up   0)
            (fast-rt  0)
            (rej-cnt  0)
            (kv-cnt   0)
            (states   (jlist (jref root "states"))))
        (for-each
          (lambda (st)
            (let ((act    (jstr st "lastAction"))
                  (q-aup  (jint (jref st "auditUpgrades")))
                  (q-frt  (jint (jref st "fastRoutes")))
                  (q-rej  (jint (jref st "rejectedRequests")))
                  (q-kv   (jint (jref st "kvBlocksSized")))
                  (q-adn  (jint (jref st "auditDowngrades")))
                  (q-un   (jint (jref st "unalignedKvViolations"))))
              (cond
               ((string=? act "init") (void))
               ((string=? act "resolve-audit-upgrade")
                (let ((r (resolve-kernel-capability AppleM2ProCapabilityMatrix. 'bf16 'fast-b1-gemv 'audit)))
                  (assert-eq! 'itf-audit-upgraded-op (.@ r op) 'tiled-amx)
                  (assert-true! 'itf-audit-0ulp (.@ r audit-0ulp?))
                  (set! aud-up (fx+ aud-up 1))))
               ((string=? act "resolve-audit-direct")
                (let ((r (resolve-kernel-capability AppleM2ProCapabilityMatrix. 'bf16 'tiled-amx 'audit)))
                  (assert-eq! 'itf-audit-direct-op (.@ r op) 'tiled-amx)
                  (assert-true! 'itf-audit-direct-0ulp (.@ r audit-0ulp?))))
               ((string=? act "resolve-fast")
                (let ((r (resolve-kernel-capability AppleM2ProCapabilityMatrix. 'bf16 'fast-b1-gemv 'fast)))
                  (assert-eq! 'itf-fast-op (.@ r op) 'fast-b1-gemv)
                  (assert-false! 'itf-fast-not-0ulp (.@ r audit-0ulp?))
                  (set! fast-rt (fx+ fast-rt 1))))
               ((string=? act "reject-unsupported")
                (let ((raised? #f))
                  (with-catch
                    (lambda (_e) (set! raised? #t))
                    (lambda ()
                      (resolve-kernel-capability AppleM2ProCapabilityMatrix. 'unknown-dtype 'tiled-amx 'audit)))
                  (assert-true! 'itf-rejected-unknown-dtype raised?)
                  (set! rej-cnt (fx+ rej-cnt 1))))
               ((or (string=? act "size-kv-fp8")
                    (string=? act "size-kv-bf16")
                    (string=? act "size-kv-f32"))
                (let* ((dt (cond ((string=? act "size-kv-fp8") 'fp8_e4m3)
                                 ((string=? act "size-kv-bf16") 'bf16)
                                 (else 'f32)))
                       (sz (model-spec-kv-block-bytes cfg 16 dt)))
                  (assert-eq! 'itf-kv-64b-aligned (fxremainder sz 64) 0)
                  (assert-true! 'itf-kv-pos (fx> sz 0))
                  (set! kv-cnt (fx+ kv-cnt 1)))))
              (assert-eq! 'itf-aud-up aud-up q-aup)
              (assert-eq! 'itf-fast-rt fast-rt q-frt)
              (assert-eq! 'itf-rej rej-cnt q-rej)
              (assert-eq! 'itf-kv kv-cnt q-kv)
              (assert-eq! 'itf-zero-adn 0 q-adn)
              (assert-eq! 'itf-zero-un 0 q-un)))
          states)))))

(def (probe-boundary-model-spec-and-matrix!)
  ;; 1. ModelSpec dimension divisibility and fail-closed validation
  (let ((cfg (model-spec->config TransformerSpec.)))
    (assert-eq! 'spec-head-dim (model-arch-config-head-dim cfg) 64)
    ;; KV block bytes across all dtype branches including non-64-multiple raw (tokens=1, head-dim=2 -> raw=16 -> aligned=64)
    (assert-eq! 'kv-f32  (model-spec-kv-block-bytes cfg 16 'f32)      32768)
    (assert-eq! 'kv-f16  (model-spec-kv-block-bytes cfg 16 'f16)      16384)
    (assert-eq! 'kv-bf16 (model-spec-kv-block-bytes cfg 16 'bf16)     16384)
    (assert-eq! 'kv-fp8  (model-spec-kv-block-bytes cfg 16 'fp8_e4m3)  8192)
    (assert-eq! 'kv-def  (model-spec-kv-block-bytes cfg 16 'other)    16384)
    ;; Test exact 64-byte alignment rounding on small raw size (1 layer * 1 tok * 2 * 4 * 2 * 1B = 16B -> 64B)
    (let* ((tiny-spec (.mix (.o n-layers: 1 hidden-dim: 8 n-heads: 4 n-kv-heads: 4) TransformerSpec.))
           (tiny-cfg  (model-spec->config tiny-spec)))
      (assert-eq! 'kv-align-16-to-64 (model-spec-kv-block-bytes tiny-cfg 1 'fp8_e4m3) 64))

    ;; Tensor bindings: base (9), +qkv-bias (12), +qk-norm (11), +both (14)
    (assert-eq! 'bindings-base (length (model-spec-tensor-bindings cfg 0)) 9)
    (let* ((bias-cfg (model-spec->config (.mix (.o has-qkv-bias?: #t) TransformerSpec.)))
           (norm-cfg (model-spec->config (.mix (.o has-qk-norm?: #t) TransformerSpec.)))
           (both-cfg (model-spec->config (.mix (.o has-qkv-bias?: #t has-qk-norm?: #t) TransformerSpec.))))
      (assert-eq! 'bindings-bias (length (model-spec-tensor-bindings bias-cfg 0)) 12)
      (assert-eq! 'bindings-norm (length (model-spec-tensor-bindings norm-cfg 0)) 11)
      (assert-eq! 'bindings-both (length (model-spec-tensor-bindings both-cfg 0)) 14)
      ;; Resolve special & layer roles in both gguf & hf formats
      (assert-eq! 'res-embed-gguf (model-spec-resolve-tensor-name both-cfg 'gguf 'tok-embed 0) "token_embd.weight")
      (assert-eq! 'res-embed-hf   (model-spec-resolve-tensor-name both-cfg 'hf   'tok-embed 0) "model.embed_tokens.weight")
      (assert-eq! 'res-rms-gguf   (model-spec-resolve-tensor-name both-cfg 'gguf 'rms-final 0) "output_norm.weight")
      (assert-eq! 'res-rms-hf     (model-spec-resolve-tensor-name both-cfg 'hf   'rms-final 0) "model.norm.weight")
      (assert-eq! 'res-lm-gguf    (model-spec-resolve-tensor-name both-cfg 'gguf 'lm-head   0) "output.weight")
      (assert-eq! 'res-lm-hf      (model-spec-resolve-tensor-name both-cfg 'hf   'lm-head   0) "lm_head.weight")
      (assert-eq! 'res-wq-gguf    (model-spec-resolve-tensor-name both-cfg 'gguf 'wq        2) "blk.2.attn_q.weight")
      (assert-eq! 'res-wq-hf      (model-spec-resolve-tensor-name both-cfg 'hf   'wq        2) "model.layers.2.self_attn.q_proj.weight")
      (assert-eq! 'res-bq-gguf    (model-spec-resolve-tensor-name both-cfg 'gguf 'bq        1) "blk.1.attn_q.bias")
      (assert-eq! 'res-qn-hf      (model-spec-resolve-tensor-name both-cfg 'hf   'q-norm    1) "model.layers.1.self_attn.q_norm.weight")
      (let ((bad-role? #f))
        (with-catch (lambda (_e) (set! bad-role? #t))
                    (lambda () (model-spec-resolve-tensor-name both-cfg 'gguf 'nonexistent 0)))
        (assert-true! 'unknown-role-rejected bad-role?))))

  ;; Reject invalid ModelSpec dimensions (non-divisible hidden/heads, heads/kv-heads, odd head-dim, <=0 layers)
  (for-each
    (lambda (bad-override)
      (let ((raised? #f))
        (with-catch (lambda (_e) (set! raised? #t))
                    (lambda () (model-spec->config (.mix bad-override TransformerSpec.))))
        (assert-true! 'bad-model-spec-rejected raised?)))
    (list (.o n-layers: 0)
          (.o hidden-dim: 250 n-heads: 4 n-kv-heads: 4)
          (.o hidden-dim: 256 n-heads: 4 n-kv-heads: 3)
          (.o hidden-dim: 12  n-heads: 4 n-kv-heads: 4)))

  ;; 2. Kernel capability matrix: CLOS around audit upgrades, row lookup, supports?, lower, fail-closed
  (assert-true!  'matrix-row-bf16 (not (not (matrix-row-for-dtype AppleM2ProCapabilityMatrix. 'bf16))))
  (assert-false! 'matrix-row-miss (matrix-row-for-dtype AppleM2ProCapabilityMatrix. 'no-such-dtype))
  (assert-true!  'matrix-sup-amx  (matrix-supports? AppleM2ProCapabilityMatrix. 'bf16 'tiled-amx))
  (assert-true!  'matrix-sup-aud  (matrix-supports? AppleM2ProCapabilityMatrix. 'bf16 'audit-0ulp))
  (assert-false! 'matrix-sup-bad  (matrix-supports? AppleM2ProCapabilityMatrix. 'bf16 'bogus-op))

  ;; All 3 fast-b1-* ops automatically upgraded under 'audit regime
  (let ((r1 (resolve-kernel-capability AppleM2ProCapabilityMatrix. 'bf16 'fast-b1-gemv 'audit))
        (r2 (resolve-kernel-capability AppleM4MaxCapabilityMatrix. 'bf16 'fast-b1-swiglu 'audit))
        (r3 (resolve-kernel-capability CudaSm90CapabilityMatrix.   'bf16 'fast-b1-multi 'audit))
        (r4 (resolve-kernel-capability PortableCpuCapabilityMatrix. 'bf16 'fused-swiglu 'fast)))
    (assert-eq! 'audit-gemv-upgrade   (.@ r1 op) 'tiled-amx)
    (assert-eq! 'audit-swiglu-upgrade (.@ r2 op) 'fused-swiglu)
    (assert-eq! 'audit-multi-upgrade  (.@ r3 op) 'fused-multi)
    (assert-true! 'audit-r1-0ulp (.@ r1 audit-0ulp?))
    (assert-true! 'audit-r2-0ulp (.@ r2 audit-0ulp?))
    (assert-true! 'audit-r3-0ulp (.@ r3 audit-0ulp?))
    (assert-true! 'fused-swiglu-0ulp (.@ r4 audit-0ulp?)))

  ;; Unsupported op cell fails closed
  (let ((bad-op? #f))
    (with-catch (lambda (_e) (set! bad-op? #t))
                (lambda () (resolve-kernel-capability AppleM2ProCapabilityMatrix. 'bf16 'unsupported-op 'fast)))
    (assert-true! 'unsupported-op-rejected bad-op?))

  ;; `.lower` on matrix & row returns valid canonical alist
  (let ((low (.call AppleM2ProCapabilityMatrix. .lower)))
    (assert-eq! 'lower-backend (cdr (assq 'backend low)) 'apple-metal)
    (assert-true! 'lower-dtypes-pos (fx> (cdr (assq 'dtype-count low)) 0))))

(def (probe-concurrency-8thread-matrix-and-spec!)
  (let* ((cfg (model-spec->config TransformerSpec.))
         (errs (make-atomic-fxbox 0))
         (workers
          (let lp ((tid 0) (acc '()))
            (if (fx>= tid 8)
              acc
              (lp (fx+ tid 1)
                  (cons
                    (spawn
                      (lambda ()
                        (let step ((k 0))
                          (when (fx< k 30)
                            (let ((r (resolve-kernel-capability AppleM2ProCapabilityMatrix. 'bf16 'fast-b1-gemv 'audit))
                                  (kv (model-spec-kv-block-bytes cfg 16 'bf16)))
                              (unless (and (eq? (.@ r op) 'tiled-amx)
                                           (.@ r audit-0ulp?)
                                           (fx= kv 16384))
                                (atomic-fxbox-fetch-add! errs 1 (memory-order acquire-release))))
                            (step (fx+ k 1))))))
                    acc))))))
    (for-each host-thread-join! workers)
    (assert-eq! 'storm-matrix-zero-errors (atomic-fxbox-ref errs (memory-order acquire)) 0)))

(def (main . args)
  (when (null? args)
    (error "usage: gxi model-spec-and-kernel-capability-matrix-safety-itf-conformance.ss <itf.json> ..."))
  (for-each replay-itf-trace! args)
  (probe-boundary-model-spec-and-matrix!)
  (emit-refute-probe! "boundary" "model-spec-and-kernel-capability-matrix-safety:spec-sizing-and-audit-0ulp-bounds")
  (probe-concurrency-8thread-matrix-and-spec!)
  (emit-refute-probe! "concurrency" "model-spec-and-kernel-capability-matrix-safety:concurrent-8thread-audit-resolution"))
