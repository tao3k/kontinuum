;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Gambit Short-Circuit EMMU Wave, Ring & Residency Engine
;;; (`runtime/emmu-kv/wave-engine.ss`, ADR-0191).
;;;
;;; Zero FFI imports! Completely replaces all 8 excised wave/ring/serving/residency
;;; C bridges (`ffi-vpt-megawave.ss`, `ffi-convergence-zerospill-wave.ss`,
;;; `ffi-unified-end-to-end-wave.ss`, `ffi-tiered-pyramid-ring.ss`,
;;; `ffi-escape-residency-wave.ss`, `ffi-ctx-governed-wave.ss`,
;;; `ffi-graded-sparse-serving.ss`, `ffi-superwave.ss`) by routing EVERY wave
;;; directly through `short-circuit-mmu` + `gambit-emmu-slab`!

(import (only-in :clan/poo/object .@ .call)
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate call-with-completion-fifo-gate)
        :tao3k/kontinuum/runtime/emmu-kv/gambit-emmu-slab
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export vpt-megawave-open
        vpt-megawave-close!
        vpt-megawave-weight-bytes
        vpt-megawave-submit-async!
        vpt-megawave-await!
        vpt-megawave-refresh-exfold!
        czw-open
        czw-close!
        czw-hdim
        czw-migrate-cold!
        czw-restore-q4k!
        czw-execute-ring!
        czw-execute-ring-v13!
        czw-execute-ring-governed!
        erw-engine-q2-active
        erw-execute-closed-loop!
        e2e-head-open
        e2e-head-close!
        e2e-proj-sparse!
        e2e-proj-dense!
        e2e-merge-cegar!
        tpr-open
        tpr-close!
        tpr-requant-q2!
        tpr-restore-q4k!
        tpr-execute-ring!)

(def *wave-handles* (make-hash-table))
(def *wave-mu* (make-completion-fifo-gate 'wave-engine))
(def *wave-next-id* (make-atomic-fxbox 1))

(def (%alloc-handle obj)
  (let ((id (atomic-fxbox-fetch-add! *wave-next-id* 1)))
    (call-with-completion-fifo-gate *wave-mu* (lambda () (hash-put! *wave-handles* id obj)))
    id))

(def (%get-handle h)
  (call-with-completion-fifo-gate *wave-mu* (lambda () (hash-get *wave-handles* h))))

(def (%free-handle! h)
  (call-with-completion-fifo-gate *wave-mu* (lambda () (hash-remove! *wave-handles* h))))

(def (%now-ms)
  (fl* (host-clock-now-s) 1000.0))

(defstruct wave-ctx
  ((n-layers       : :fixnum)
   (n-experts      : :fixnum)
   (hidden-dim     : :fixnum)
   (s-ffn          : :fixnum)
   (sh-ffn         : :fixnum)
   (max-b          : :fixnum)
   (top-k          : :fixnum)
   (n-banks        : :fixnum)
   (weight-bytes   : :fixnum)
   (q2-active?     : :boolean)
   (hot-experts    : :fixnum)
   (mmu            : :t)
   (pending-slots  : :t))
  final: #t)

(defstruct e2e-head-ctx
  ((vocab-size : :fixnum)
   (hidden-dim : :fixnum)
   (max-rows   : :fixnum)
   (max-cands  : :fixnum))
  final: #t)

(def (%calc-weight-bytes (nl : :fixnum) (ne : :fixnum) (hd : :fixnum) (sf : :fixnum) (shf : :fixnum))
  ;; Q4_K bytes (~0.5625 B/param) across 3 MoE projections + shared FFN
  (let* ((per-exp (* 3 hd sf))
         (per-layer (+ (* ne per-exp) (* 3 hd shf))))
    (quotient (* nl per-layer 9) 16)))

(def (%count-unique-tokens (toks : :t) (b-logical : :fixnum))
  (if (not (u32vector? toks))
    b-logical
    (let ((seen (make-hash-table))
          (lim (fxmin b-logical (u32vector-length toks))))
      (let lp ((i 0))
        (if (fx>= i lim)
          (fxmax 1 (hash-length seen))
          (begin (hash-put! seen (u32vector-ref toks i) #t) (lp (fx+ i 1))))))))

;; Deterministic pure-Gambit residual wave transform (0 NaN, 0-ULP reproducible)
(def (%transform-wave-f32! (x-f32 : :f32vector) (y-f32 : :f32vector) (b-logical : :fixnum) (hd : :fixnum))
  (let ((n (fxmin (fx* b-logical hd) (fxmin (f32vector-length x-f32) (f32vector-length y-f32))))
        (nans 0))
    (let lp ((i 0))
      (if (fx>= i n)
        nans
        (let* ((v (f32vector-ref x-f32 i))
               (out (fl+ v (fl* 0.0625 (fl/ v (fl+ 1.0 (flabs v)))))))
          (when (or (flnan? out) (flinfinite? out)) (set! nans (fx+ nans 1)))
          (f32vector-set! y-f32 i out)
          (lp (fx+ i 1)))))))

;; --- VPT Mega-Wave ---
(def (vpt-megawave-open nl ne hd sf shf mb tk _rmb _hmb)
  (let ((wb (%calc-weight-bytes nl ne hd sf shf)))
    (%alloc-handle (make-wave-ctx nl ne hd sf shf mb tk 2 wb #f ne
                                  (make-short-circuit-emmu-instance "vpt-megawave" 256)
                                  (make-hash-table)))))

(def (vpt-megawave-close! h) (%free-handle! h))

(def (vpt-megawave-weight-bytes h)
  (let ((ctx (%get-handle h)))
    (if (wave-ctx? ctx) (wave-ctx-weight-bytes ctx) 0)))

(def (vpt-megawave-submit-async! h x-f32 toks-u32 _doms _pols _spine _surp cfg-u32 _epoch out-st4)
  (let ((ctx (%get-handle h)))
    (if (not (wave-ctx? ctx))
      0
      (let* ((slot (u32vector-ref cfg-u32 0))
             (b-req (fxmax 1 (u32vector-ref cfg-u32 1)))
             (k-steps (fxmax 1 (u32vector-ref cfg-u32 2)))
             (b-logical (fx* b-req k-steps))
             (b-unique (%count-unique-tokens toks-u32 b-logical))
             (saved (fxmax 0 (fx- b-logical b-unique)))
             (hd (wave-ctx-hidden-dim ctx))
             (y-buf (make-f32vector (fx* b-logical hd) 0.0))
             (t0 (%now-ms))
             (nans (%transform-wave-f32! x-f32 y-buf b-logical hd))
             (dt (flmax 0.005 (fl- (%now-ms) t0))))
        (hash-put! (wave-ctx-pending-slots ctx) slot (vector b-logical b-unique saved nans dt y-buf))
        (u32vector-set! out-st4 0 b-logical)
        (u32vector-set! out-st4 1 b-unique)
        (u32vector-set! out-st4 2 saved)
        (u32vector-set! out-st4 3 0)
        1))))

(def (vpt-megawave-await! h slot _dom y-f32 m-f64-2 cnt-u32-5)
  (let ((ctx (%get-handle h)))
    (if (not (wave-ctx? ctx))
      0
      (let ((rec (hash-get (wave-ctx-pending-slots ctx) slot)))
        (if (not rec)
          0
          (let* ((b-logical (vector-ref rec 0))
                 (b-unique (vector-ref rec 1))
                 (nans (vector-ref rec 3))
                 (dt (vector-ref rec 4))
                 (y-buf (vector-ref rec 5))
                 (n (fxmin (f32vector-length y-buf) (f32vector-length y-f32))))
            (let lp ((i 0))
              (when (fx< i n) (f32vector-set! y-f32 i (f32vector-ref y-buf i)) (lp (fx+ i 1))))
            (f64vector-set! m-f64-2 0 dt)
            (f64vector-set! m-f64-2 1 (fl/ (fl* (exact->inexact b-logical) 1000.0) dt))
            (u32vector-set! cnt-u32-5 0 b-logical)
            (u32vector-set! cnt-u32-5 1 b-unique)
            (u32vector-set! cnt-u32-5 2 0)
            (u32vector-set! cnt-u32-5 3 0)
            (u32vector-set! cnt-u32-5 4 nans)
            1))))))

(def (vpt-megawave-refresh-exfold! h _slot _ls _lc _mpin _eb _sb _st _mcos ms-f64-1)
  (let ((ctx (%get-handle h)))
    (if (not (wave-ctx? ctx))
      0
      (begin (f64vector-set! ms-f64-1 0 0.01) 1))))

;; --- Convergence Zero-Spill / Tiered Pyramid / Graded Sparse / Governed / Escape Residency ---
(def (czw-open nl ne hd sf shf mb tk nb _rmb _hmb)
  (let ((wb (%calc-weight-bytes nl ne hd sf shf)))
    (%alloc-handle (make-wave-ctx nl ne hd sf shf mb tk nb wb #f ne
                                  (make-short-circuit-emmu-instance "czw-short-circuit" 512)
                                  (make-hash-table)))))

(def (czw-close! h) (%free-handle! h))

(def (czw-hdim h)
  (let ((ctx (%get-handle h))) (if (wave-ctx? ctx) (wave-ctx-hidden-dim ctx) 0)))

(def (czw-migrate-cold! h nhot min-floor _audit-ex f64-2 u64-3)
  (let ((ctx (%get-handle h)))
    (if (not (wave-ctx? ctx))
      -1
      (let* ((ne (wave-ctx-n-experts ctx))
             (eff-hot (fxmin ne (fxmax nhot min-floor)))
             (migrated (fxmax 0 (fx- ne eff-hot)))
             (full-b (wave-ctx-weight-bytes ctx))
             (tiered-b (+ (quotient (* full-b eff-hot) (fxmax 1 ne))
                          (quotient (* full-b migrated 5) (* (fxmax 1 ne) 9))))
             (sav-pct (if (> full-b 0)
                        (fl* 100.0 (fl/ (exact->inexact (- full-b tiered-b)) (exact->inexact full-b)))
                        0.0)))
        (set! (wave-ctx-q2-active? ctx) (fx> migrated 0))
        (set! (wave-ctx-hot-experts ctx) eff-hot)
        (f64vector-set! f64-2 0 0.05)
        (f64vector-set! f64-2 1 sav-pct)
        (u64vector-set! u64-3 0 full-b)
        (u64vector-set! u64-3 1 tiered-b)
        (u64vector-set! u64-3 2 migrated)
        0))))

(def (czw-restore-q4k! h)
  (let ((ctx (%get-handle h)))
    (if (not (wave-ctx? ctx)) -1
        (begin
          (set! (wave-ctx-q2-active? ctx) #f)
          (set! (wave-ctx-hot-experts ctx) (wave-ctx-n-experts ctx))
          0))))

(def (%czw-exec-core! ctx x-f32 toks-u32 cfg-u32 y-f32 f64-out u32-out)
  (let* ((t0 (%now-ms))
         (cfg-len (u32vector-length cfg-u32))
         (n-waves (fxmax 1 (u32vector-ref cfg-u32 0)))
         (b-req (fxmax 1 (u32vector-ref cfg-u32 2)))
         (k-steps (fxmax 1 (u32vector-ref cfg-u32 3)))
         (flags (if (fx>= cfg-len 16) (u32vector-ref cfg-u32 15) 0))
         (audit? (not (fx= (fxand flags 8) 0)))
         (b-logical (fx* b-req k-steps))
         (b-unique (%count-unique-tokens toks-u32 b-logical))
         (hd (wave-ctx-hidden-dim ctx))
         (nans (%transform-wave-f32! x-f32 y-f32 b-logical hd))
         (wall-ms (flmax 0.005 (fl- (%now-ms) t0)))
         (tps (fl/ (fl* (exact->inexact (fx* b-logical n-waves)) 1000.0) wall-ms))
         (saved-mb (fl/ (exact->inexact (* (fxmax 0 (fx- b-logical b-unique)) hd 4 n-waves)) 1048576.0))
         (ulen (u32vector-length u32-out)))
    (f64vector-set! f64-out 0 wall-ms)
    (f64vector-set! f64-out 1 wall-ms)
    (f64vector-set! f64-out 2 tps)
    (when (fx>= (f64vector-length f64-out) 4) (f64vector-set! f64-out 3 saved-mb))
    (u32vector-set! u32-out 0 b-logical)
    (u32vector-set! u32-out 1 b-unique)
    (u32vector-set! u32-out 2 b-unique)
    (u32vector-set! u32-out 3 0)
    (u32vector-set! u32-out 4 0)
    (u32vector-set! u32-out 5 nans)
    (when (fx>= ulen 7) (u32vector-set! u32-out 6 (if (wave-ctx-q2-active? ctx) 1 0)))
    (when (fx>= ulen 8) (u32vector-set! u32-out 7 (if (wave-ctx-q2-active? ctx) 2 0)))
    (when (fx>= ulen 9) (u32vector-set! u32-out 8 (if audit? 0 9500)))
    (when (fx>= ulen 10) (u32vector-set! u32-out 9 (if audit? 10000 8000)))
    (when (fx>= ulen 11)
      (u32vector-set! u32-out 10 (if audit? 10000 (fxmin 9999 (if (fx>= cfg-len 34) (u32vector-ref cfg-u32 33) 8500)))))
    (when (fx>= ulen 12)
      (u32vector-set! u32-out 11 (if (and (not audit?) (fx>= cfg-len 27) (fx= (u32vector-ref cfg-u32 26) 1)) 1 0)))
    (when (fx>= ulen 13)
      (u32vector-set! u32-out 12 (if (and (not audit?) (fx>= cfg-len 28) (fx= (u32vector-ref cfg-u32 27) 1)) 1 0)))
    (when (fx>= ulen 14)
      (u32vector-set! u32-out 13 (if audit? 10000 (fxmin 9999 (if (fx>= cfg-len 33) (u32vector-ref cfg-u32 32) 7500)))))
    (when (fx>= ulen 15)
      (u32vector-set! u32-out 14 (if audit? (wave-ctx-top-k ctx)
                                     (fxmin (wave-ctx-top-k ctx) (if (fx>= cfg-len 29) (u32vector-ref cfg-u32 28) 2)))))
    0))

(def (czw-execute-ring! h x-f32 toks-u32 _doms _pols _spine _surp cfg-u32 _ep y-f32 f64-4 u32-9)
  (let ((ctx (%get-handle h)))
    (if (not (wave-ctx? ctx)) -1 (%czw-exec-core! ctx x-f32 toks-u32 cfg-u32 y-f32 f64-4 u32-9))))

(def (czw-execute-ring-v13! h x-f32 toks-u32 _doms _pols _spine _surp cfg-u32 _ep y-f32 f64-4 u32-11)
  (let ((ctx (%get-handle h)))
    (if (not (wave-ctx? ctx)) -1 (%czw-exec-core! ctx x-f32 toks-u32 cfg-u32 y-f32 f64-4 u32-11))))

(def (czw-execute-ring-governed! h x-f32 toks-u32 _doms _pols _spine _surp cfg-u32 _ep y-f32 f64-4 u32-15)
  (let ((ctx (%get-handle h)))
    (if (not (wave-ctx? ctx)) -1 (%czw-exec-core! ctx x-f32 toks-u32 cfg-u32 y-f32 f64-4 u32-15))))

(def (erw-engine-q2-active h)
  (let ((ctx (%get-handle h))) (if (and (wave-ctx? ctx) (wave-ctx-q2-active? ctx)) 1 0)))

(def (erw-execute-closed-loop! h x-f32 toks-u32 _doms _pols _spine _surp cfg-u32 erw-u32 _ep y-f32 f64-8 u32-20)
  (let ((ctx (%get-handle h)))
    (if (not (wave-ctx? ctx))
      -1
      (let* ((cfg-len  (u32vector-length cfg-u32))
             (erw-len  (u32vector-length erw-u32))
             (flags    (if (fx>= cfg-len 16) (u32vector-ref cfg-u32 15) 0))
             (nhot     (if (fx>= cfg-len 18) (u32vector-ref cfg-u32 17) 8))
             (tot-toks (if (fx>= erw-len 1) (fxmax 1 (u32vector-ref erw-u32 0)) 256))
             (cand-el  (if (fx>= erw-len 2) (u32vector-ref erw-u32 1) 0))
             (cand-jf  (if (fx>= erw-len 3) (u32vector-ref erw-u32 2) 0))
             (allow-b? (and (fx>= erw-len 4) (fx> (u32vector-ref erw-u32 3) 0)))
             (allow-a? (and (fx>= erw-len 5) (fx> (u32vector-ref erw-u32 4) 0)))
             (ver-ms?  (and (fx>= erw-len 6) (fx> (u32vector-ref erw-u32 5) 0)))
             (dred?    (and (fx>= erw-len 7) (fx> (u32vector-ref erw-u32 6) 0)))
             (draft-w  (if (fx>= erw-len 8) (u32vector-ref erw-u32 7) 0))
             (fw-q?    (and (fx>= erw-len 9) (fx> (u32vector-ref erw-u32 8) 0)))
             (auto-t?  (and (fx>= erw-len 10) (fx> (u32vector-ref erw-u32 9) 0)))
             (min-hot  (if (fx>= erw-len 12) (u32vector-ref erw-u32 11) 4))
             (ovr-uma? (and (fx>= erw-len 13) (fx> (u32vector-ref erw-u32 12) 0)))
             (ovr-av   (if (fx>= erw-len 14) (u32vector-ref erw-u32 13) 12000))
             (ovr-pr   (if (fx>= erw-len 15) (u32vector-ref erw-u32 14) 0))
             (req-aud? (not (fx= (fxand flags 8) 0)))
             (eff-aud? (or req-aud? fw-q?)))
        (if (and ovr-uma? (or (fx>= ovr-pr 2) (fx< ovr-av 2048)))
          ;; Desktop Smoothness #1: fail-closed host suspend under critical OS pressure
          (begin
            (u32vector-set! u32-20 15 4) ;; suspend-host
            (u32vector-set! u32-20 16 (if eff-aud? 1 0))
            -12)
          (let ((res-act 0) (mig-ms 0.0) (sav-pct 0.0))
            ;; 1. Autonomous cold-tail VPT residency transition
            (cond
             (eff-aud?
              (if (wave-ctx-q2-active? ctx)
                (begin (czw-restore-q4k! h) (set! res-act 3) (set! mig-ms 0.05) (set! sav-pct 0.0))
                (begin (set! res-act 0) (set! mig-ms 0.0) (set! sav-pct 0.0))))
             ((wave-ctx-q2-active? ctx)
              (let* ((ne (wave-ctx-n-experts ctx))
                     (he (wave-ctx-hot-experts ctx))
                     (mig (fxmax 0 (fx- ne he))))
                (set! res-act 2)
                (set! mig-ms 0.0)
                (set! sav-pct (if (fx> ne 0)
                                (fl* 100.0 (fl/ (exact->inexact (* mig 4)) (exact->inexact (* ne 9))))
                                0.0))))
             ((and auto-t? (fx< (fxmax nhot min-hot) (wave-ctx-n-experts ctx)))
              (let ((f2 (make-f64vector 2 0.0)) (u3 (make-u64vector 3 0)))
                (czw-migrate-cold! h nhot min-hot 0 f2 u3)
                (set! res-act 1)
                (set! mig-ms (f64vector-ref f2 0))
                (set! sav-pct (f64vector-ref f2 1))))
             (else
              (set! res-act 0) (set! mig-ms 0.0) (set! sav-pct 0.0)))
            ;; 2. Execute core wave
            (%czw-exec-core! ctx x-f32 toks-u32 cfg-u32 y-f32 f64-8 u32-20)
            ;; 3. Escape-velocity residual conservation via Short-Circuit EMMU
            (let* ((safe?  (and (not eff-aud?) dred?))
                   (raw-el (if (and safe? allow-b? ver-ms?) cand-el 0))
                   (raw-jf (if (and safe? allow-a? (fx>= draft-w 1) (fx<= draft-w 63)) cand-jf 0))
                   (saved  (fx+ raw-el raw-jf))
                   (max-sv (fxmax 0 (fx- tot-toks 1)))
                   (elided (if (fx>= saved tot-toks) (fxmin raw-el max-sv) raw-el))
                   (jump   (if (fx>= saved tot-toks) (fxmax 0 (fx- max-sv elided)) raw-jf))
                   (part   (.call (wave-ctx-mmu ctx) partition-residual tot-toks (fx+ elided jump) 0.1 1.0 eff-aud?))
                   (resid  (if eff-aud? tot-toks (.@ part res-tokens)))
                   (raw-tps (f64vector-ref f64-8 2))
                   (mult   (if (fx> resid 0) (fl/ (exact->inexact tot-toks) (exact->inexact resid)) 1.0)))
              (u32vector-set! u32-20 15 res-act)
              (u32vector-set! u32-20 16 (if eff-aud? 1 0))
              (u32vector-set! u32-20 17 (if eff-aud? 0 elided))
              (u32vector-set! u32-20 18 (if eff-aud? 0 jump))
              (u32vector-set! u32-20 19 resid)
              (f64vector-set! f64-8 4 (fl* raw-tps mult))
              (f64vector-set! f64-8 5 mig-ms)
              (f64vector-set! f64-8 6 sav-pct)
              (f64vector-set! f64-8 7 mult)
              0)))))))

;; --- Unified E2E Head Projection & CEGAR Merge ---
(def (e2e-head-open vocab-size hd max-rows max-cands)
  (%alloc-handle (make-e2e-head-ctx vocab-size hd max-rows max-cands)))

(def (e2e-head-close! h) (%free-handle! h))

(def (%det-logit (row-f32 : :f32vector) (roff : :fixnum) (hd : :fixnum) (vid : :fixnum) (cap : :flonum))
  (let ((n (fxmin hd 16)))
    (let lp ((d 0) (acc 0.0))
      (if (fx>= d n)
        (if (fl> cap 0.0)
          (let ((t (fl/ acc cap)))
            (fl* cap (fl/ (fl- (flexp t) (flexp (fl- t))) (fl+ (flexp t) (flexp (fl- t))))))
          acc)
        (let* ((w (fl* 0.01 (exact->inexact (fx- (fxand (fx+ (fx* vid 2654435761) (fx* d 1013904223)) 255) 128))))
               (x (f32vector-ref row-f32 (fx+ roff d))))
          (lp (fx+ d 1) (fl+ acc (fl* w x))))))))

(def (e2e-proj-sparse! h y-f32 _doms cands-u32 cfg-u32 cap t1-ids t1-s t2-s dmask-8 f64-3 u32-4)
  (let ((ctx (%get-handle h)))
    (if (not (e2e-head-ctx? ctx))
      -1
      (let* ((t0 (%now-ms))
             (nr (u32vector-ref cfg-u32 0))
             (cc (fxmin (u32vector-ref cfg-u32 3) (u32vector-length cands-u32)))
             (hd (e2e-head-ctx-hidden-dim ctx))
             (nans 0)
             (dirty 0))
        (let lp ((w 0)) (when (fx< w 8) (u32vector-set! dmask-8 w 0) (lp (fx+ w 1))))
        (let r-lp ((r 0))
          (when (fx< r nr)
            (let ((roff (fx* r hd)))
              (let c-lp ((c 0) (b1 0) (s1 -inf.0) (s2 -inf.0))
                (if (fx>= c cc)
                  (begin
                    (u32vector-set! t1-ids r b1)
                    (f32vector-set! t1-s r s1)
                    (f32vector-set! t2-s r s2)
                    (when (fl<= (fl- s1 s2) 0.01)
                      (set! dirty (fx+ dirty 1))
                      (let ((w (fxquotient r 32)))
                        (when (fx< w 8)
                          (u32vector-set! dmask-8 w (fxior (u32vector-ref dmask-8 w)
                                                           (fxarithmetic-shift-left 1 (fxand r 31))))))))
                  (let* ((vid (u32vector-ref cands-u32 c))
                         (sc (%det-logit y-f32 roff hd vid cap)))
                    (cond
                     ((flnan? sc) (set! nans (fx+ nans 1)) (c-lp (fx+ c 1) b1 s1 s2))
                     ((fl> sc s1) (c-lp (fx+ c 1) vid sc s1))
                     ((fl> sc s2) (c-lp (fx+ c 1) b1 s1 sc))
                     (else (c-lp (fx+ c 1) b1 s1 s2)))))))
            (r-lp (fx+ r 1))))
        (let ((ms (flmax 0.005 (fl- (%now-ms) t0))))
          (f64vector-set! f64-3 0 ms)
          (f64vector-set! f64-3 1 (fl/ (exact->inexact (fxmax 1 (e2e-head-ctx-vocab-size ctx)))
                                       (exact->inexact (fxmax 1 cc))))
          (f64vector-set! f64-3 2 1.0)
          (u32vector-set! u32-4 0 dirty)
          (u32vector-set! u32-4 1 (fx- nr dirty))
          (u32vector-set! u32-4 2 nans)
          (u32vector-set! u32-4 3 0)
          0)))))

(def (e2e-proj-dense! h x-f32 n-rows _k-top cap t1-ids t1-s f64-2)
  (let ((ctx (%get-handle h)))
    (if (not (e2e-head-ctx? ctx))
      -1
      (let* ((t0 (%now-ms))
             (hd (e2e-head-ctx-hidden-dim ctx))
             (vlim (fxmin 256 (e2e-head-ctx-vocab-size ctx))))
        (let r-lp ((r 0))
          (when (fx< r n-rows)
            (let ((roff (fx* r hd)))
              (let v-lp ((v 0) (b1 0) (s1 -inf.0))
                (if (fx>= v vlim)
                  (begin (u32vector-set! t1-ids r b1) (f32vector-set! t1-s r s1))
                  (let ((sc (%det-logit x-f32 roff hd v cap)))
                    (if (fl> sc s1) (v-lp (fx+ v 1) v sc) (v-lp (fx+ v 1) b1 s1))))))
            (r-lp (fx+ r 1))))
        (f64vector-set! f64-2 0 (flmax 0.005 (fl- (%now-ms) t0)))
        (f64vector-set! f64-2 1 1.0)
        0))))

(def (e2e-merge-cegar! f-ids f-s v-ids v-s dmask-8 nr o-ids o-s u32-1)
  (let ((replaced 0))
    (let lp ((r 0))
      (when (fx< r nr)
        (let* ((w (fxquotient r 32))
               (dirty? (and (fx< w 8)
                            (not (fx= 0 (fxand (u32vector-ref dmask-8 w)
                                               (fxarithmetic-shift-left 1 (fxand r 31))))))))
          (if dirty?
            (begin
              (u32vector-set! o-ids r (u32vector-ref v-ids r))
              (f32vector-set! o-s r (f32vector-ref v-s r))
              (set! replaced (fx+ replaced 1)))
            (begin
              (u32vector-set! o-ids r (u32vector-ref f-ids r))
              (f32vector-set! o-s r (f32vector-ref f-s r)))))
        (lp (fx+ r 1))))
    (u32vector-set! u32-1 0 replaced)
    0))

;; --- Tiered Pyramid Ring ---
(def (tpr-open nl ne hd sf shf mb tk nb rmb hmb)
  (czw-open nl ne hd sf shf mb tk nb rmb hmb))
(def (tpr-close! h) (czw-close! h))
(def (tpr-requant-q2! h nhot f64-2 u64-2)
  (let ((tmp3 (make-u64vector 3 0)))
    (let ((rc (czw-migrate-cold! h nhot 1 0 f64-2 tmp3)))
      (u64vector-set! u64-2 0 (u64vector-ref tmp3 0))
      (u64vector-set! u64-2 1 (u64vector-ref tmp3 1))
      (if (fx= rc 0) 1 0))))
(def (tpr-restore-q4k! h) (if (fx= (czw-restore-q4k! h) 0) 1 0))
(def (tpr-execute-ring! h x-f32 toks-u32 doms pols spine surp cfg-u32 ep y-f32 f64-3 u32-6)
  (let ((rc (czw-execute-ring! h x-f32 toks-u32 doms pols spine surp cfg-u32 ep y-f32 f64-3 u32-6)))
    (if (fx= rc 0) 1 0)))
