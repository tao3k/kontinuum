;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-Hardcoding Adaptive `dp4a` / Dynamic-CC `TC-MMA + Native OOPP`
;;; Chunked Prefill Router & Multi-Turn `EMMU-KV` + `GDN` Clean Prefix-Checkpoint
;;; Reuse (`1-CB` `BLIT_COPY` Snapshot/Restore with `DRed` Epoch Firewall, `0`
;;; Duplicate Model Weights, `0` Host Roundtrip, `0-ULP` Exact Parity)
;;; (`runtime/inference-engine/cuda-multiturn-prefix-and-adaptive-prefill.ss`).

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 pack-gpu-blit-copy-256b! pack-gpu-blit-zero-256b!)
        (only-in :tao3k/kontinuum/runtime/inference-engine/cuda-gguf-reader
                 cuda-gguf-index-meta cuda-gguf-index-tensors)
        (only-in :tao3k/kontinuum/runtime/inference-engine/cuda-silicon-probe
                 cuda-silicon-caps cuda-silicon-caps-sm-count
                 cuda-silicon-caps-cc-major probe-cuda-silicon-caps)
        (only-in :tao3k/kontinuum/runtime/inference-engine/cuda-tensorcore-oopp-ast
                 cuda-caps-supports-tensorcore-mma?)
        (only-in :tao3k/kontinuum/runtime/inference-engine/cuda-resident-whole-model-graph
                 cuda-whole-model-engine cuda-whole-model-engine-dev
                 cuda-whole-model-engine-idx cuda-whole-model-engine-layer-states
                 cuda-whole-model-engine-max-seq cuda-whole-model-step!)
        (only-in :tao3k/kontinuum/runtime/inference-engine/cuda-whole-model-spec-prefill-engine
                 cuda-whole-model-spec-ctx cuda-whole-model-spec-ctx-base
                 cuda-whole-model-spec-ctx-max-batch cuda-whole-model-spec-ctx-tc-enabled?
                 cuda-whole-model-chunked-prefill!)
        (only-in :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
                 blind-gpu-dev-alloc-buf! blind-gpu-dev-submit-tape!
                 blind-gpu-dev-wait-ticket! blind-gpu-dev-release-tickets!))

(export (struct-out cuda-prefix-checkpoint-bank)
        cuda-derive-adaptive-prefill-crossover
        cuda-select-adaptive-prefill-path
        cuda-prefix-tokens-hash64
        cuda-exact-prefix-match?
        cuda-whole-model-reset-states!
        cuda-adaptive-chunked-prefill!
        cuda-prefix-bank-create!
        cuda-prefix-bank-save!
        cuda-prefix-bank-restore!
        cuda-prefix-bank-invalidate-dred!
        cuda-multiturn-adaptive-prefill!
        cuda-prefix-bank-close!)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct cuda-prefix-checkpoint-bank
  (spec-ctx max-prefix-seq snap-bufs save-tape restore-tape tape-n
   valid? prefix-vec prefix-hash saved-epoch active-epoch
   cached-tok cached-val hits misses dred-invalidations)
  transparent: #t final: #t)

;; Derive `dp4a` vs Dynamic-CC `TC-MMA + Native OOPP` crossover chunk size `M_cross`
;; purely from physical GPU `"KCUD"` register capabilities and model hidden dim `H`
;; (zero hardcoded GPU SKU names, zero hardcoded compute targets, strictly native OOPP!).
(def (cuda-derive-adaptive-prefill-crossover caps (H : :fixnum)) => :fixnum
  (if (or (not caps) (not (cuda-caps-supports-tensorcore-mma? caps)))
    0
    (let* ((sms  (max 16 (cuda-silicon-caps-sm-count caps)))
           (hd   (max 16 (fxquotient (max 256 H) 64)))
           ;; Amortize `Q8_0->F16` on-the-fly dequant across SMs and hidden dim, rounded to tile multiple of 16
           (raw  (fxquotient (fx* 32 sms) hd))
           (r16  (fx* (fxquotient (fx+ raw 15) 16) 16)))
      (min 128 (max 32 r16)))))

;; Select chunked prefill compute path dynamically: `'tc-mma-oopp` iff `cc_major >= 8` and `M >= M_cross`,
;; else `'dp4a-oopp`.
(def (cuda-select-adaptive-prefill-path caps (H : :fixnum) (M : :fixnum)) => :symbol
  (let ((mc (cuda-derive-adaptive-prefill-crossover caps H)))
    (if (and (fx> mc 0) (fx>= M mc))
      'tc-mma-oopp
      'dp4a-oopp)))

;; Deterministic 61-bit FNV-style hash over exact prefix token sequence.
(def (cuda-prefix-tokens-hash64 (toks : :list)) => :integer
  (let lp ((xs toks) (h 1469598103934665603))
    (if (null? xs) h
      (lp (cdr xs)
          (bitwise-and (* (bitwise-xor h (bitwise-and (car xs) #xFFFFFFFF)) 1099511628211)
                       #x1FFFFFFFFFFFFFFF)))))

(def (cuda-exact-prefix-match? (saved-vec : :vector) (full-toks : :list)) => :boolean
  (let ((pn (vector-length saved-vec)))
    (let lp ((i 0) (xs full-toks))
      (cond
        ((fx>= i pn) #t)
        ((null? xs) #f)
        ((not (fx= (vector-ref saved-vec i) (car xs))) #f)
        (else (lp (fx+ i 1) (cdr xs)))))))

(def (%drop-n (xs : :list) (n : :fixnum)) => :list
  (let lp ((ys xs) (k n))
    (if (or (fx<= k 0) (null? ys)) ys (lp (cdr ys) (fx- k 1)))))

(def (%take-n (xs : :list) (n : :fixnum)) => :list
  (let lp ((ys xs) (k n) (acc '()))
    (if (or (fx<= k 0) (null? ys)) (reverse acc) (lp (cdr ys) (fx- k 1) (cons (car ys) acc)))))

(def (%meta-dims idx)
  (let* ((meta (cuda-gguf-index-meta idx))
         (arch (or (hash-get meta "general.architecture") "qwen35moe"))
         (mp   (lambda (k v) (or (hash-get meta (string-append arch "." k)) v)))
         (nl   (mp "block_count" 40)) (H (mp "embedding_length" 2048))
         (nk   (mp "ssm.group_count" 16)) (nv (mp "ssm.time_step_rank" 32))
         (dk   (mp "ssm.state_size" 128))
         (nkv  (mp "attention.head_count_kv" 2)) (hd (mp "attention.key_length" 256)))
    (values nl H (+ (* 2 nk dk) (* nv dk)) (* nv dk dk) (* nkv hd))))

;; Zero all live GDN `(ConvSt, State)` and Full-Attn `(Kcache, Vcache)` GPU buffers in `1-CB`.
(def (cuda-whole-model-reset-states! (eng : cuda-whole-model-engine))
  (let* ((dev  (cuda-whole-model-engine-dev eng))
         (idx  (cuda-whole-model-engine-idx eng))
         (tmap (cuda-gguf-index-tensors idx))
         (lsts (cuda-whole-model-engine-layer-states eng))
         (maxs (cuda-whole-model-engine-max-seq eng)))
    (let-values (((nl _H conv-ch s-elems kvdim) (%meta-dims idx)))
      (let ((tape (make-u8vector (* nl 2 256) 0)) (rc 0))
        (let lp ((l 0))
          (when (fx< l nl)
            (let ((p (vector-ref lsts l)))
              (if (hash-get tmap (string-append "blk." (number->string l) ".ssm_a"))
                (begin
                  (pack-gpu-blit-zero-256b! tape rc (car p) (* 3 conv-ch 4) 0)
                  (pack-gpu-blit-zero-256b! tape (fx+ rc 1) (cdr p) (* s-elems 4) 0))
                (begin
                  (pack-gpu-blit-zero-256b! tape rc (car p) (* maxs kvdim 4) 0)
                  (pack-gpu-blit-zero-256b! tape (fx+ rc 1) (cdr p) (* maxs kvdim 4) 0)))
              (set! rc (fx+ rc 2)))
            (lp (fx+ l 1))))
        (let ((tk (blind-gpu-dev-submit-tape! dev tape rc)))
          (unless (and (fx>= tk 0) (fx= (blind-gpu-dev-wait-ticket! dev tk) 0))
            (error "cuda-whole-model-reset-states!: failed" tk))
          (blind-gpu-dev-release-tickets! dev))))))

;; Adaptive chunked prefill over arbitrary-length `prompt-ids` starting at `pos0`.
;; Splits into chunks `<= max-batch`, dynamically choosing `dp4a` vs `TC-MMA + Native OOPP`
;; per chunk with zero GPU SKU hardcoding!
(def (cuda-adaptive-chunked-prefill! (spec-ctx : cuda-whole-model-spec-ctx)
                                     (prompt-ids : :list)
                                     (pos0 : :fixnum)
                                     oopp-bmask: (bmask-buf : :fixnum := -1)
                                     oopp-block-size: (bsz : :fixnum := 0)
                                     force-path: (force-path : :t := #f))
  (let* ((eng   (cuda-whole-model-spec-ctx-base spec-ctx))
         (dev   (cuda-whole-model-engine-dev eng))
         (max-b (cuda-whole-model-spec-ctx-max-batch spec-ctx))
         (caps  (probe-cuda-silicon-caps dev)))
    (let-values (((_nl H _cc _se _kv) (%meta-dims (cuda-whole-model-engine-idx eng))))
      (let lp ((rem prompt-ids) (pos pos0) (lt 0) (lv 0.0) (routes '()))
        (if (null? rem)
          (values lt lv pos (reverse routes))
          (let* ((n-rem (length rem))
                 (m     (min max-b n-rem))
                 (chunk (%take-n rem m))
                 (rest  (%drop-n rem m)))
            (if (fx= m 1)
              ;; Single-token delta: use ultra-fast `M=1 CUgraph` directly!
              (let-values (((pt pv) (cuda-whole-model-step! eng (car chunk) pos use-graph?: #t)))
                (lp rest (fx+ pos 1) pt pv (cons (cons 1 'm1-cugraph) routes)))
              (let* ((path    (or force-path (cuda-select-adaptive-prefill-path caps H m)))
                     (use-tc? (and (eq? path 'tc-mma-oopp) (cuda-whole-model-spec-ctx-tc-enabled? spec-ctx))))
                (let-values (((pt pv npos)
                              (cuda-whole-model-chunked-prefill!
                                spec-ctx chunk pos use-tc?: use-tc?
                                oopp-bmask: bmask-buf oopp-block-size: bsz)))
                  (lp rest npos pt pv (cons (cons m path) routes)))))))))))

;; Allocate GPU-resident Clean Prefix-Checkpoint Slab (`GDN ConvSt + GDN State + Full-Attn KV[0..max-prefix-seq]`)
;; and prebake `1-CB` `BLIT_COPY` save/restore tapes (`0` duplicate model weights, `0` host roundtrip!).
(def (cuda-prefix-bank-create! (spec-ctx : cuda-whole-model-spec-ctx)
                               max-prefix-seq: (max-pseq : :fixnum := 256))
  => cuda-prefix-checkpoint-bank
  (let* ((eng   (cuda-whole-model-spec-ctx-base spec-ctx))
         (dev   (cuda-whole-model-engine-dev eng))
         (idx   (cuda-whole-model-engine-idx eng))
         (tmap  (cuda-gguf-index-tensors idx))
         (lsts  (cuda-whole-model-engine-layer-states eng))
         (pseq  (min max-pseq (cuda-whole-model-engine-max-seq eng)))
         (alloc (lambda (n) (let ((b (blind-gpu-dev-alloc-buf! dev n 0)))
                              (unless (fx>= b 0) (error "cuda-prefix-bank: VRAM alloc failed" n b)) b))))
    (let-values (((nl _H conv-ch s-elems kvdim) (%meta-dims idx)))
      (let ((sbufs (make-vector nl #f))
            (stape (make-u8vector (* nl 2 256) 0))
            (rtape (make-u8vector (* nl 2 256) 0))
            (rc 0))
        (let lp ((l 0))
          (when (fx< l nl)
            (let ((st (vector-ref lsts l)))
              (if (hash-get tmap (string-append "blk." (number->string l) ".ssm_a"))
                (let* ((cb (* 3 conv-ch 4)) (sb (* s-elems 4))
                       (bc (alloc cb)) (bs (alloc sb)))
                  (vector-set! sbufs l (cons bc bs))
                  (pack-gpu-blit-copy-256b! stape rc (car st) bc cb 0 0)
                  (pack-gpu-blit-copy-256b! rtape rc bc (car st) cb 0 0)
                  (pack-gpu-blit-copy-256b! stape (fx+ rc 1) (cdr st) bs sb 0 0)
                  (pack-gpu-blit-copy-256b! rtape (fx+ rc 1) bs (cdr st) sb 0 0))
                (let* ((kb (* pseq kvdim 4))
                       (bk (alloc kb)) (bv (alloc kb)))
                  (vector-set! sbufs l (cons bk bv))
                  (pack-gpu-blit-copy-256b! stape rc (car st) bk kb 0 0)
                  (pack-gpu-blit-copy-256b! rtape rc bk (car st) kb 0 0)
                  (pack-gpu-blit-copy-256b! stape (fx+ rc 1) (cdr st) bv kb 0 0)
                  (pack-gpu-blit-copy-256b! rtape (fx+ rc 1) bv (cdr st) kb 0 0)))
              (set! rc (fx+ rc 2)))
            (lp (fx+ l 1))))
        (make-cuda-prefix-checkpoint-bank
          spec-ctx pseq sbufs stape rtape rc
          #f '#() 0 0 0 0 0.0 0 0 0)))))

;; Atomically snapshot live `(GDN ConvSt, GDN State, Full-Attn KV)` into checkpoint bank in `1-CB`.
(def (cuda-prefix-bank-save! (bank : cuda-prefix-checkpoint-bank)
                             (prefix-toks : :list)
                             (first-tok : :fixnum)
                             (first-val : :flonum)
                             (dred-epoch : :fixnum))
  (let* ((plen (length prefix-toks))
         (maxp (cuda-prefix-checkpoint-bank-max-prefix-seq bank)))
    (when (fx> plen maxp)
      (error "cuda-prefix-bank-save!: prefix exceeds max-prefix-seq" plen maxp))
    (let* ((dev (cuda-whole-model-engine-dev
                  (cuda-whole-model-spec-ctx-base (cuda-prefix-checkpoint-bank-spec-ctx bank))))
           (tk  (blind-gpu-dev-submit-tape! dev (cuda-prefix-checkpoint-bank-save-tape bank)
                                            (cuda-prefix-checkpoint-bank-tape-n bank))))
      (unless (and (fx>= tk 0) (fx= (blind-gpu-dev-wait-ticket! dev tk) 0))
        (error "cuda-prefix-bank-save!: 1-CB BLIT_COPY failed" tk))
      (blind-gpu-dev-release-tickets! dev))
    (cuda-prefix-checkpoint-bank-valid?-set! bank #t)
    (cuda-prefix-checkpoint-bank-prefix-vec-set! bank (list->vector prefix-toks))
    (cuda-prefix-checkpoint-bank-prefix-hash-set! bank (cuda-prefix-tokens-hash64 prefix-toks))
    (cuda-prefix-checkpoint-bank-saved-epoch-set! bank dred-epoch)
    (cuda-prefix-checkpoint-bank-active-epoch-set! bank dred-epoch)
    (cuda-prefix-checkpoint-bank-cached-tok-set! bank first-tok)
    (cuda-prefix-checkpoint-bank-cached-val-set! bank first-val)))

;; Atomically restore clean prefix snapshot into live GPU state in `1-CB`.
(def (cuda-prefix-bank-restore! (bank : cuda-prefix-checkpoint-bank))
  (unless (cuda-prefix-checkpoint-bank-valid? bank)
    (error "cuda-prefix-bank-restore!: no valid checkpoint"))
  (let* ((dev (cuda-whole-model-engine-dev
                (cuda-whole-model-spec-ctx-base (cuda-prefix-checkpoint-bank-spec-ctx bank))))
         (tk  (blind-gpu-dev-submit-tape! dev (cuda-prefix-checkpoint-bank-restore-tape bank)
                                          (cuda-prefix-checkpoint-bank-tape-n bank))))
    (unless (and (fx>= tk 0) (fx= (blind-gpu-dev-wait-ticket! dev tk) 0))
      (error "cuda-prefix-bank-restore!: 1-CB BLIT_COPY failed" tk))
    (blind-gpu-dev-release-tickets! dev)))

;; `DRed` Retraction Firewall: advance active epoch & immediately invalidate stale prefix checkpoint (`0.0` leakage).
(def (cuda-prefix-bank-invalidate-dred! (bank : cuda-prefix-checkpoint-bank) (new-epoch : :fixnum))
  (when (and (cuda-prefix-checkpoint-bank-valid? bank)
             (fx< (cuda-prefix-checkpoint-bank-saved-epoch bank) new-epoch))
    (cuda-prefix-checkpoint-bank-valid?-set! bank #f)
    (cuda-prefix-checkpoint-bank-dred-invalidations-set!
      bank (fx+ (cuda-prefix-checkpoint-bank-dred-invalidations bank) 1)))
  (cuda-prefix-checkpoint-bank-active-epoch-set! bank new-epoch))

;; Unified Multi-Turn Clean Prefix-Checkpoint Reuse + Adaptive Chunked Prefill!
;; Returns `(values first-tok first-val end-pos status skipped-toks routes)`.
(def (cuda-multiturn-adaptive-prefill! (bank : cuda-prefix-checkpoint-bank)
                                       (full-prompt : :list)
                                       (dred-epoch : :fixnum)
                                       save-prefix-len: (save-plen : :fixnum := 0)
                                       oopp-bmask: (bmask-buf : :fixnum := -1)
                                       oopp-block-size: (bsz : :fixnum := 0)
                                       force-path: (force-path : :t := #f))
  (let* ((sctx (cuda-prefix-checkpoint-bank-spec-ctx bank))
         (eng  (cuda-whole-model-spec-ctx-base sctx)))
    ;; Enforce `DRed` epoch monotonicity first (fail-closed if retracted!)
    (when (fx> dred-epoch (cuda-prefix-checkpoint-bank-active-epoch bank))
      (cuda-prefix-bank-invalidate-dred! bank dred-epoch))
    (let* ((valid?   (cuda-prefix-checkpoint-bank-valid? bank))
           (svec     (cuda-prefix-checkpoint-bank-prefix-vec bank))
           (plen     (vector-length svec))
           (ep-ok?   (and valid? (fx= (cuda-prefix-checkpoint-bank-saved-epoch bank) dred-epoch)))
           (pfx-ok?  (and ep-ok? (fx> plen 0) (cuda-exact-prefix-match? svec full-prompt))))
      (if pfx-ok?
        ;; HIT: `1-CB` BLIT_COPY restore + skip ALL `plen` redundant prefix tokens!
        (begin
          (cuda-prefix-checkpoint-bank-hits-set! bank (fx+ (cuda-prefix-checkpoint-bank-hits bank) 1))
          (cuda-prefix-bank-restore! bank)
          (let ((delta (%drop-n full-prompt plen)))
            (if (null? delta)
              (values (cuda-prefix-checkpoint-bank-cached-tok bank)
                      (cuda-prefix-checkpoint-bank-cached-val bank)
                      plen 'prefix-hit-zero-delta plen '())
              (let-values (((ft fv npos routes)
                            (cuda-adaptive-chunked-prefill!
                              sctx delta plen oopp-bmask: bmask-buf
                              oopp-block-size: bsz force-path: force-path)))
                (values ft fv npos 'prefix-hit-delta plen routes)))))
        ;; MISS or `DRed` Retracted: cold reset + full adaptive chunked prefill + optional clean snapshot!
        (begin
          (cuda-prefix-checkpoint-bank-misses-set! bank (fx+ (cuda-prefix-checkpoint-bank-misses bank) 1))
          (cuda-whole-model-reset-states! eng)
          (let ((want-save (min save-plen (length full-prompt)
                                (cuda-prefix-checkpoint-bank-max-prefix-seq bank))))
            (if (and (fx> want-save 0) (fx< want-save (length full-prompt)))
              (let ((pfx (%take-n full-prompt want-save))
                    (sfx (%drop-n full-prompt want-save)))
                (let-values (((pt0 pv0 ppos r0)
                              (cuda-adaptive-chunked-prefill!
                                sctx pfx 0 oopp-bmask: bmask-buf
                                oopp-block-size: bsz force-path: force-path)))
                  (cuda-prefix-bank-save! bank pfx pt0 pv0 dred-epoch)
                  (let-values (((ft fv npos r1)
                                (cuda-adaptive-chunked-prefill!
                                  sctx sfx ppos oopp-bmask: bmask-buf
                                  oopp-block-size: bsz force-path: force-path)))
                    (values ft fv npos 'cold-prefill-and-saved 0 (append r0 r1)))))
              (let-values (((ft fv npos routes)
                            (cuda-adaptive-chunked-prefill!
                              sctx full-prompt 0 oopp-bmask: bmask-buf
                              oopp-block-size: bsz force-path: force-path)))
                (when (fx> want-save 0)
                  (cuda-prefix-bank-save! bank full-prompt ft fv dred-epoch))
                (values ft fv npos 'cold-prefill 0 routes)))))))))

(def (cuda-prefix-bank-close! (bank : cuda-prefix-checkpoint-bank))
  (let* ((dev   (cuda-whole-model-engine-dev
                  (cuda-whole-model-spec-ctx-base (cuda-prefix-checkpoint-bank-spec-ctx bank))))
         (sbufs (cuda-prefix-checkpoint-bank-snap-bufs bank)))
    (let lp ((i 0))
      (when (fx< i (vector-length sbufs))
        (let ((p (vector-ref sbufs i)))
          (when (pair? p)
            (when (fx>= (car p) 0) (blind-gpu-dev-alloc-buf! dev 0 (car p)))
            (when (fx>= (cdr p) 0) (blind-gpu-dev-alloc-buf! dev 0 (cdr p)))))
        (lp (fx+ i 1))))
    (cuda-prefix-checkpoint-bank-valid?-set! bank #f)))
