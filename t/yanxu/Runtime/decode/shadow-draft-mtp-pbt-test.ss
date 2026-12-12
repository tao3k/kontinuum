;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based, Adversarial Red-Blue, Concurrent Actor, and Live Apple Metal
;;; Verification Suite for Wait-Free Double-Buffered Shadow Draft Head and
;;; Spine-First MoE Tree Shaper (`t/yanxu/Runtime/decode/shadow-draft-mtp-pbt-test.ss`).

(import :std/test
        :std/sync/threads
        :tao3k/kontinuum/std/algorithms/shadow-draft-head
        :tao3k/kontinuum/runtime/decode/shadow-draft-mtp-driver
        :tao3k/kontinuum/runtime/decode/engine
        :tao3k/kontinuum/models/mtl-graph/registry
        :tao3k/kontinuum/runtime/decode/device-program
        (only-in "../../../../dev/check-actuator-boundary.ss"
                 assert-pure-scheme-control-plane-boundary!))

(export shadow-draft-mtp-pbt-test)

(def (%lcg-next s)
  (modulo (+ (* s 1103515245) 12345) 2147483648))

(def (%make-unit-sketch d seed)
  (let ((v (make-f64vector d 0.0)))
    (let lp ((i 0) (s seed) (ss 0.0))
      (if (fx>= i d)
        (let ((inv (if (fl> ss 1.0e-12) (fl/ 1.0 (flsqrt ss)) 1.0)))
          (do ((j 0 (fx+ j 1))) ((fx>= j d) v)
            (f64vector-set! v j (fl* (f64vector-ref v j) inv))))
        (let* ((ns (%lcg-next s))
               (x  (fl- (fl/ (exact->inexact (fxand ns 1023)) 512.0) 1.0)))
          (f64vector-set! v i x)
          (lp (fx+ i 1) ns (fl+ ss (fl* x x))))))))

(def (%clone-snap-with-mod snap acc-bp w0-val)
  (let* ((d  (shadow-draft-snapshot-latent-dim snap))
         (wt (make-f64vector (fx* d d) 0.0)))
    (subf64vector-move! (shadow-draft-snapshot-w-trans snap) 0 (fx* d d) wt 0)
    (f64vector-set! wt 0 w0-val)
    (make-shadow-draft-snapshot
      (shadow-draft-snapshot-gen snap)
      d
      (shadow-draft-snapshot-active-cap snap)
      (shadow-draft-snapshot-n-active snap)
      wt
      (shadow-draft-snapshot-proto-toks snap)
      (shadow-draft-snapshot-proto-vecs snap)
      (shadow-draft-snapshot-proto-counts snap)
      (shadow-draft-snapshot-bg-keys snap)
      (shadow-draft-snapshot-bg-next snap)
      (shadow-draft-snapshot-bg-counts snap)
      (shadow-draft-snapshot-tok->slot snap)
      acc-bp
      #t
      (shadow-draft-snapshot-footprint-bytes snap))))

;; Deterministic mock decode backend for end-to-end exact zero-ULP engine parity.
(def (%make-mock-oracle-backend seq-vec)
  (let* ((pos-box (box 0))
         (mseq    (vector-length seq-vec))
         (next-at (lambda (p)
                    (if (and (fx>= p 0) (fx< p mseq))
                      (vector-ref seq-vec p)
                      999999))))
    (make-decode-backend
      ;; step-fn
      (lambda (_tok _temp _seed)
        (let* ((p   (unbox pos-box))
               (nxt (next-at p)))
          (set-box! pos-box (fx+ p 1))
          (values nxt 0)))
      ;; verify-batch-fn
      (lambda (toks-s32 n _temp _seed out-s32)
        (let ((p0 (unbox pos-box)))
          (let lp ((i 0))
            (let ((tgt (next-at (fx+ p0 i))))
              (s32vector-set! out-s32 i tgt)
              (if (and (fx< (fx+ i 1) n)
                       (fx= (s32vector-ref toks-s32 (fx+ i 1)) tgt))
                (lp (fx+ i 1))
                (begin
                  (set-box! pos-box (fx+ p0 i 1))
                  (values (fx+ i 1) 0)))))))
      ;; verify-tree-fn
      (lambda (toks-s32 pars-s32 _masks n _akb _temp _seed out-s32)
        (let ((p0 (unbox pos-box)))
          (let lp ((cur-node 0) (depth 0))
            (let ((tgt (next-at (fx+ p0 depth))))
              (s32vector-set! out-s32 depth tgt)
              (let find-child ((j (fx+ cur-node 1)))
                (cond
                  ((fx>= j n)
                   (set-box! pos-box (fx+ p0 depth 1))
                   (values (fx+ depth 1) 0))
                  ((and (fx= (s32vector-ref pars-s32 j) cur-node)
                        (fx= (s32vector-ref toks-s32 j) tgt))
                   (lp j (fx+ depth 1)))
                  (else (find-child (fx+ j 1)))))))))
      #f #f #f
      (lambda () (unbox pos-box))
      (lambda () (fx+ mseq 64))
      '(999999))))

(def shadow-draft-mtp-pbt-test
  (test-suite "Double-Buffered Shadow Draft Head & Spine-First MoE Tree Shaper"

    (test-case "footprint cap (<= 32 MiB) and idle-core UMA quota clamp (<= 5%)"
      (let ((hd (create-shadow-draft-head 64 2048 25 4)))
        (check (<= (shadow-draft-memory-bytes hd) +shadow-draft-max-bytes+) => #t)
        (check (<= (shadow-draft-bg-uma-pct hd) +shadow-draft-max-bg-uma-pct+) => #t)
        (check (>= (- 100 (shadow-draft-bg-uma-pct hd)) 95) => #t)
        ;; Adversarial UMA quota theft attempts are clamped strictly to [0, 5]
        (check (shadow-draft-set-bg-uma-pct! hd 80) => 5)
        (check (shadow-draft-set-bg-uma-pct! hd -7) => 0)
        (check (shadow-draft-set-bg-uma-pct! hd 4) => 4)
        (shadow-draft-close! hd)))

    (test-case "dual publish gate rejects NaN, Inf, and holdout regressions while promoting strict gain"
      (let* ((hd   (create-shadow-draft-head 32 256 4 1000))
             (base (shadow-draft-active-snapshot hd))
             (nan-cand (%clone-snap-with-mod base 9500 +nan.0))
             (inf-cand (%clone-snap-with-mod base 9500 +inf.0))
             (good1    (%clone-snap-with-mod base 4200 1.0))
             (reg-cand (%clone-snap-with-mod base 3800 1.0))
             (eq-cand  (%clone-snap-with-mod base 4200 1.0))
             (good2    (%clone-snap-with-mod base 6500 1.0)))
        ;; NaN and +inf.0 must NEVER publish even with high holdout score and UMA theft attempt
        (check (shadow-draft-try-publish-candidate! hd nan-cand 40) => #f)
        (check (shadow-draft-try-publish-candidate! hd inf-cand 40) => #f)
        (check (shadow-draft-active-gen hd) => 0)
        (check (shadow-draft-bg-uma-pct hd) => 5)
        ;; Strict finite gain promotes atomically
        (check (shadow-draft-try-publish-candidate! hd good1 4) => #t)
        (check (shadow-draft-active-gen hd) => 1)
        (check (shadow-draft-active-accept-bp hd) => 4200)
        ;; Holdout regression and tie must be rejected
        (check (shadow-draft-try-publish-candidate! hd reg-cand 4) => #f)
        (check (shadow-draft-try-publish-candidate! hd eq-cand 4) => #f)
        (check (shadow-draft-active-gen hd) => 1)
        ;; Strictly higher finite snapshot promotes to gen 2
        (check (shadow-draft-try-publish-candidate! hd good2 3) => #t)
        (check (shadow-draft-active-gen hd) => 2)
        (check (shadow-draft-active-accept-bp hd) => 6500)
        (let ((tel (shadow-draft-telemetry hd)))
          (check (hash-ref tel "publishes") => 2)
          (check (hash-ref tel "nan_rejects") => 2)
          (check (hash-ref tel "holdout_rejects") => 2)
          (check (hash-ref tel "active_finite") => #t))
        (shadow-draft-close! hd)))

    (test-case "concurrent wait-free readers observe zero torn snapshots during actor distillation"
      (let* ((hd (create-shadow-draft-head 32 256 5 4))
             (d  32)
             (pat (vector 11 22 33 44 11 22 33 44 11 22 33 44 11 22 33 44))
             (sks (vector (%make-unit-sketch d 101)
                          (%make-unit-sketch d 202)
                          (%make-unit-sketch d 303)
                          (%make-unit-sketch d 404)))
             (torn-box (box 0))
             (readers
               (map (lambda (rid)
                      (thread-start!
                        (make-thread
                          (lambda ()
                            (do ((k 0 (fx+ k 1))) ((fx>= k 120))
                              (let ((s (shadow-draft-active-snapshot hd)))
                                (unless (shadow-snapshot-all-finite? s)
                                  (set-box! torn-box (fx+ (unbox torn-box) 1))))
                              (shadow-draft-propose hd 11 22 3 (vector-ref sks (fxmodulo k 4)))))
                          (string->symbol (string-append "shadow-reader-" (number->string rid))))))
                    '(1 2 3 4))))
        ;; Stream structured transitions through background Actor
        (do ((i 0 (fx+ i 1))) ((fx>= i 48))
          (let ((tk (vector-ref pat (fxmodulo i 16)))
                (sk (vector-ref sks (fxmodulo i 4))))
            (shadow-draft-enqueue-observation! hd tk sk #f)))
        (check (shadow-draft-flush-actor! hd) => #t)
        (for-each thread-join! readers)
        (check (unbox torn-box) => 0)
        (check (>= (shadow-draft-active-gen hd) 1) => #t)
        (check (shadow-snapshot-all-finite? (shadow-draft-active-snapshot hd)) => #t)
        (shadow-draft-close! hd)))

    (test-case "unconditional zero-ULP target verification PBT across 200 adversarial drafts"
      (let lp ((trial 0) (seed 9001) (ok-cnt 0))
        (if (fx>= trial 200)
          (check ok-cnt => 200)
          (let* ((s1 (%lcg-next seed))
                 (v-scores (let mk ((i 0) (s s1) (v (make-s32vector 16 0)))
                             (if (fx>= i 16)
                               v
                               (let ((ns (%lcg-next s)))
                                 (s32vector-set! v i (fxmodulo ns 1000))
                                 (mk (fx+ i 1) ns v)))))
                 (v-star (let fmax ((i 1) (bi 0) (bv (s32vector-ref v-scores 0)))
                           (if (fx>= i 16)
                             bi
                             (let ((val (s32vector-ref v-scores i)))
                               (if (fx> val bv) (fmax (fx+ i 1) i val) (fmax (fx+ i 1) bi bv))))))
                 (adv-draft (if (fx= (fxmodulo trial 5) 0) -1 (fxmodulo (%lcg-next s1) 16)))
                 (exact-fn  (lambda (t) (if (and (fx>= t 0) (fx< t 16)) (s32vector-ref v-scores t) -1)))
                 (out       (shadow-draft-verify-zero-ulp exact-fn v-star adv-draft))
                 (exact-ok? (= (exact-fn out) (exact-fn v-star))))
            (lp (fx+ trial 1) (%lcg-next s1) (if exact-ok? (fx+ ok-cnt 1) ok-cnt))))))

    (test-case "spine-first MoE tree shaper enforces U <= 8 union budget, narrow forks, and ROI shrink"
      (let* ((sh   (create-moe-spine-shaper #t 4 64 24 6 4 15.0))
             (toks (make-s32vector 32 0))
             (pars (make-s32vector 32 -1))
             ;; Adversarial router predicting disjoint expert sets across wide branches
             (adv-exp-fn (lambda (depth tok fork?)
                           (if (fx= depth 0)
                             '(0 1 2 3)
                             (if fork?
                               (list (fx+ 20 tok) (fx+ 40 tok))
                               (list (fx+ 3 depth))))))
             (wide-forks '((0 . 101) (0 . 102) (0 . 103) (1 . 104) (1 . 105) (2 . 106))))
        ;; Union budget must be strictly clamped to <= 8 on sparse MoE, fork width <= 2
        (check (moe-spine-shaper-union-budget sh) => 8)
        (check (moe-spine-shaper-max-fork-width sh) => 2)
        (let-values (((n-nodes u-cnt)
                      (moe-spine-shape-tree! sh 10 '(11 12 13 14 15 16) wide-forks 16 toks pars adv-exp-fn)))
          (check (<= u-cnt 8) => #t)
          (check (>= n-nodes 4) => #t)
          (check (> (moe-spine-shaper-union-caps-enforced sh) 0) => #t)
          ;; Spine-first: nodes 1..4 must be the primary spine 11,12,13,14 chained linearly
          (check (s32vector-ref toks 1) => 11)
          (check (s32vector-ref pars 1) => 0)
          (check (s32vector-ref toks 2) => 12)
          (check (s32vector-ref pars 2) => 1))
        ;; Conservation inequality check: U=6 beats B=1 at k_acc=2
        (check (moe-spine-beats-b1? 1 8 2 4 6 2) => #t)
        ;; Online ROI shrink triggers on consecutive slow waves (> 15.0 ms/tok)
        (let ((d0 (moe-spine-shaper-effective-depth sh)))
          (moe-spine-record-wave-roi! sh 20.0 1)
          (moe-spine-record-wave-roi! sh 21.0 1)
          (check (< (moe-spine-shaper-effective-depth sh) d0) => #t)
          (check (>= (moe-spine-shaper-roi-shrinks sh) 1) => #t))))

    (test-case "decode-engine end-to-end integration with shadow-draft-mtp-driver (exact parity)"
      (let* ((pattern '#(10 20 30 40 50 10 20 30 40 50 10 20 30 40 50 10 20 30 40 50 10 20 30 40))
             (bk-base (%make-mock-oracle-backend pattern))
             (bk-sh   (%make-mock-oracle-backend pattern))
             (eng-b   (make-decode-engine B1BaselineDecode. bk-base))
             (eng-s   (make-decode-engine TreeSpecDecode. bk-sh))
             (drv     (create-shadow-draft-mtp-driver #f 32 256 5 8 4 2 15.0 #t 4 64 #t #f #t 1 4))
             (out-b   '())
             (out-s   '()))
        (decode-engine-attach-shadow-driver! eng-s drv)
        (decode-engine-run! eng-b 1 '(1 2 3) 20 0.0 42 (lambda (t) (set! out-b (cons t out-b))))
        (decode-engine-run! eng-s 1 '(1 2 3) 20 0.0 42 (lambda (t) (set! out-s (cons t out-s))))
        (shadow-draft-driver-flush! drv)
        (check (reverse out-s) => (reverse out-b))
        (let ((tel (shadow-draft-driver-telemetry drv)))
          (check (> (hash-ref tel "waves_observed") 0) => #t)
          (check (<= (hash-ref (hash-ref tel "shadow_head") "bg_uma_pct") 5) => #t))
        (shadow-draft-driver-close! drv)))

    (test-case "pure-Scheme control-plane boundary audit passes cleanly"
      (assert-pure-scheme-control-plane-boundary! ".")
      (check #t => #t))

    (test-case "live Apple Metal OpenJEV-4B hidden-probe and zero-ULP parity"
      (let* ((mdir (getenv "KONTINUUM_OPENJEV_MODEL_DIR" #f))
             (gguf (and mdir (string-append mdir "/backbone-q4_0.gguf")))
             (tokp (and mdir (string-append mdir "/tokenizer/tokenizer.json"))))
        (when (and gguf tokp (file-exists? gguf) (file-exists? tokp))
          (let* ((sess  (open-model-session gguf 512 tokp))
                 (g     (model-session-graph sess))
                 (eos   (model-session-eos-ids sess))
                 (probe (discover-graph-hidden-probe g)))
            (check (and probe #t) => #t)
            (check (> (graph-hidden-probe-hidden-dim probe) 0) => #t)
            (let* ((bk-b  (make-metal-graph-decode-backend g eos #f #t #f #f #f #t))
                   (eng-b (make-decode-engine B1BaselineDecode. bk-b))
                   (out-b '())
                   (out-s '()))
              ;; Baseline B=1 run
              (model-session-reset! sess)
              (model-session-begin-chat! sess "Explain compiler IR design cleanly.")
              (let ((f0   (model-session-next-input-tok sess))
                    (ptok (model-session-last-prompt-ids sess)))
                (decode-engine-run! eng-b f0 ptok 12 0.0 42
                  (lambda (t) (set! out-b (cons t out-b)))))
              ;; Shadow-draft + Spine-First driver run on same Metal session
              (let* ((bk-s  (make-metal-graph-decode-backend g eos #f #t #f #f #f #t))
                     (eng-s (make-decode-engine TreeSpecDecode. bk-s))
                     (drv   (create-shadow-draft-mtp-driver g 64 512 5 8 4 2 16.0 #f #f #f #t #t #t 1 4)))
                (decode-engine-attach-shadow-driver! eng-s drv)
                (model-session-reset! sess)
                (model-session-begin-chat! sess "Explain compiler IR design cleanly.")
                (let ((f1   (model-session-next-input-tok sess))
                      (ptok (model-session-last-prompt-ids sess)))
                  (decode-engine-run! eng-s f1 ptok 12 0.0 42
                    (lambda (t) (set! out-s (cons t out-s)))))
                (shadow-draft-driver-flush! drv)
                (check (reverse out-s) => (reverse out-b))
                (let ((tel (shadow-draft-driver-telemetry drv)))
                  (check (hash-ref tel "has_gpu_probe") => #t)
                  (check (> (hash-ref tel "waves_observed") 0) => #t)
                  (check (<= (hash-ref (hash-ref tel "shadow_head") "footprint_bytes")
                             +shadow-draft-max-bytes+) => #t)
                  (check (<= (hash-ref (hash-ref tel "shadow_head") "bg_uma_pct") 5) => #t))
                (shadow-draft-driver-close! drv)))
            (model-session-close! sess)))))))
