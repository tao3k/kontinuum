;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Yuanxu `Std.Algorithms` Engine: Wait-Free Double-Buffered Shadow
;;; Draft Head (`<= 32 MiB`, `<= 5%` Idle-Core UMA Quota, All-Finite + Holdout
;;; Acceptance Publish Gate, Unconditional Zero-ULP Target Verification) and
;;; Re-Exported Spine-First MoE Tree Shaper (`std/algorithms/shadow-draft-head.ss`).
;;;
;;; Formal Feature Name:        `shadow-draft-head`
;;; Formal Implementation Name: `double-buffered-shadow-draft-head-and-spine-first-moe-tree-shaper`

(import :std/error
        :std/sync/atomic
        :std/sync/channel
        :std/sync/completion
        :std/sync/mutex-guard
        :std/sync/threads
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        "shadow-draft-snapshot.ss"
        "moe-spine-shaper.ss")

(export
  (import: "shadow-draft-snapshot.ss")
  (import: "moe-spine-shaper.ss")
  (struct-out shadow-draft-head)
  create-shadow-draft-head
  shadow-draft-active-snapshot
  shadow-draft-active-gen
  shadow-draft-active-accept-bp
  shadow-draft-bg-uma-pct
  shadow-draft-set-bg-uma-pct!
  shadow-draft-memory-bytes
  shadow-draft-reset!
  shadow-draft-observe-sync!
  shadow-draft-try-publish-staged!
  shadow-draft-try-publish-candidate!
  shadow-draft-propose
  shadow-draft-propose-with-fork
  shadow-draft-verify-zero-ulp
  shadow-draft-enqueue-observation!
  shadow-draft-flush-actor!
  shadow-draft-close!
  shadow-draft-telemetry
  ShadowDraftHeadBase.)

(def +shadow-actor-mailbox-cap+ 32)
(def (%now-ms) (* 1000.0 (time->seconds (current-time))))

;; Isolated mutable staging buffer owned exclusively by the distillation trainer.
(defstruct %shadow-staging
  ((latent-dim    : :fixnum)
   (active-cap    : :fixnum)
   (n-active      : :fixnum)
   (w-trans       : :f64vector)
   (proto-toks    : :s32vector)
   (proto-vecs    : :f64vector)
   (proto-counts  : :u32vector)
   (bg-keys       : :u64vector)
   (bg-next       : :s32vector)
   (bg-counts     : :u32vector)
   tok->slot
   (holdout-ring  : :vector)
   (holdout-len   : :fixnum)
   (holdout-head  : :fixnum)
   (z-in          : :f64vector)
   (z-pred        : :f64vector)
   (last-sketch   : :f64vector)
   (has-last?     : :boolean)
   (prev-tok      : :fixnum)
   (cur-tok       : :fixnum)
   (distill-steps : :fixnum))
  final: #t)

(defstruct shadow-draft-head
  (active-box
   bg-uma-pct-box
   publish-count-box
   nan-reject-box
   holdout-reject-box
   quota-skip-box
   propose-count-box
   actor-drop-box
   stage-mu
   staging
   actor-ch
   actor-thread
   closed-box
   (auto-publish-every : :fixnum)
   (distill-ms-acc     : :flonum)
   (window-t0-ms       : :flonum))
  final: #t)

(def (%make-empty-staging (d : :fixnum) (cap : :fixnum))
  (make-%shadow-staging
    d cap 0
    (shadow-init-identity-f64 d)
    (make-s32vector cap -1)
    (make-f64vector (fx* cap d) 0.0)
    (make-u32vector cap 0)
    (make-u64vector +shadow-bigram-slots+ 0)
    (make-s32vector +shadow-bigram-slots+ -1)
    (make-u32vector +shadow-bigram-slots+ 0)
    (make-hash-table-eqv)
    (make-vector +shadow-draft-holdout-cap+ #f)
    0 0
    (make-f64vector d 0.0)
    (make-f64vector d 0.0)
    (make-f64vector d 0.0)
    #f -1 -1 0))

(def (create-shadow-draft-head (latent-dim : :fixnum := +shadow-draft-default-dim+)
                               (active-cap : :fixnum := +shadow-draft-default-cap+)
                               (bg-uma-pct : :fixnum := +shadow-draft-max-bg-uma-pct+)
                               (auto-publish-every : :fixnum := 8))
  (let* ((d   (fxmax 16 (fxmin 128 latent-dim)))
         (cap (fxmax 64 (fxmin 8192 active-cap)))
         (fp  (shadow-snapshot-footprint-bytes d cap)))
    (when (fx> fp +shadow-draft-max-bytes+)
      (error "shadow-draft-head footprint exceeds 32 MiB limit" fp))
    (make-shadow-draft-head
      (make-atomic-box (shadow-make-empty-snapshot d cap))
      (make-atomic-fxbox (shadow-uma-quota-clamp bg-uma-pct))
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-mutex 'shadow-draft-stage-mu)
      (%make-empty-staging d cap)
      #f #f
      (make-atomic-fxbox 0)
      (fxmax 1 auto-publish-every)
      0.0
      (%now-ms))))

;; Wait-free acquire read of the immutable active snapshot.
(def (shadow-draft-active-snapshot (hd : shadow-draft-head)) => shadow-draft-snapshot
  (:- (atomic-box-ref (shadow-draft-head-active-box hd) (memory-order acquire))
      shadow-draft-snapshot))

(def (shadow-draft-active-gen (hd : shadow-draft-head)) => :fixnum
  (shadow-draft-snapshot-gen (shadow-draft-active-snapshot hd)))

(def (shadow-draft-active-accept-bp (hd : shadow-draft-head)) => :fixnum
  (shadow-draft-snapshot-holdout-acc-bp (shadow-draft-active-snapshot hd)))

(def (shadow-draft-bg-uma-pct (hd : shadow-draft-head)) => :fixnum
  (atomic-fxbox-ref (shadow-draft-head-bg-uma-pct-box hd) (memory-order acquire)))

(def (shadow-draft-set-bg-uma-pct! (hd : shadow-draft-head) (req-pct : :fixnum)) => :fixnum
  (let ((clamped (shadow-uma-quota-clamp req-pct)))
    (atomic-fxbox-set! (shadow-draft-head-bg-uma-pct-box hd) clamped (memory-order release))
    clamped))

(def (shadow-draft-memory-bytes (hd : shadow-draft-head)) => :fixnum
  (shadow-draft-snapshot-footprint-bytes (shadow-draft-active-snapshot hd)))

(def (%ensure-staging-slot! (stg : %shadow-staging) (tok : :fixnum)) => :fixnum
  (let* ((ht  (%shadow-staging-tok->slot stg))
         (hit (hash-get ht tok)))
    (if hit
      (:- hit :fixnum)
      (let ((n   (%shadow-staging-n-active stg))
            (cap (%shadow-staging-active-cap stg))
            (pt  (%shadow-staging-proto-toks stg))
            (pc  (%shadow-staging-proto-counts stg)))
        (if (fx< n cap)
          (begin
            (s32vector-set! pt n tok)
            (u32vector-set! pc n 0)
            (hash-put! ht tok n)
            (set! (%shadow-staging-n-active stg) (fx+ n 1))
            n)
          (let lp ((i 1) (bi 0) (bc (u32vector-ref pc 0)))
            (if (fx>= i cap)
              (let ((old-tok (s32vector-ref pt bi))
                    (d       (%shadow-staging-latent-dim stg))
                    (pv      (%shadow-staging-proto-vecs stg)))
                (hash-remove! ht old-tok)
                (s32vector-set! pt bi tok)
                (u32vector-set! pc bi 0)
                (do ((j 0 (fx+ j 1))) ((fx>= j d))
                  (f64vector-set! pv (fx+ (fx* bi d) j) 0.0))
                (hash-put! ht tok bi)
                bi)
              (let ((c (u32vector-ref pc i)))
                (if (fx< c bc)
                  (lp (fx+ i 1) i c)
                  (lp (fx+ i 1) bi bc))))))))))

(def (shadow-draft-reset! (hd : shadow-draft-head) (prompt-toks '()))
  (with-owned-mutex-wait (shadow-draft-head-stage-mu hd)
    (let* ((stg        (shadow-draft-head-staging hd))
           (d          (%shadow-staging-latent-dim stg))
           (cap        (%shadow-staging-active-cap stg))
           (fresh-stg  (%make-empty-staging d cap))
           (fresh-snap (shadow-make-empty-snapshot d cap)))
      (let lp ((xs prompt-toks) (p2 -1) (p1 -1))
        (when (pair? xs)
          (let ((tk (car xs)))
            (when (and (fx>= p2 0) (fx>= p1 0))
              (shadow-bigram-insert! (%shadow-staging-bg-keys fresh-stg)
                                     (%shadow-staging-bg-next fresh-stg)
                                     (%shadow-staging-bg-counts fresh-stg)
                                     p2 p1 tk)
              (shadow-bigram-insert! (shadow-draft-snapshot-bg-keys fresh-snap)
                                     (shadow-draft-snapshot-bg-next fresh-snap)
                                     (shadow-draft-snapshot-bg-counts fresh-snap)
                                     p2 p1 tk))
            (set! (%shadow-staging-prev-tok fresh-stg) p1)
            (set! (%shadow-staging-cur-tok fresh-stg) tk)
            (lp (cdr xs) p1 tk))))
      (set! (shadow-draft-head-staging hd) fresh-stg)
      (set! (shadow-draft-head-distill-ms-acc hd) 0.0)
      (set! (shadow-draft-head-window-t0-ms hd) (%now-ms))
      (atomic-box-set! (shadow-draft-head-active-box hd) fresh-snap (memory-order release))))
  hd)

(def (%restore-staging-from-active-locked! (hd : shadow-draft-head))
  (let* ((snap (shadow-draft-active-snapshot hd))
         (stg  (shadow-draft-head-staging hd)))
    (set! (%shadow-staging-n-active stg)     (shadow-draft-snapshot-n-active snap))
    (set! (%shadow-staging-w-trans stg)      (shadow-f64vector-clone (shadow-draft-snapshot-w-trans snap)))
    (set! (%shadow-staging-proto-toks stg)   (shadow-s32vector-clone (shadow-draft-snapshot-proto-toks snap)))
    (set! (%shadow-staging-proto-vecs stg)   (shadow-f64vector-clone (shadow-draft-snapshot-proto-vecs snap)))
    (set! (%shadow-staging-proto-counts stg) (shadow-u32vector-clone (shadow-draft-snapshot-proto-counts snap)))
    (set! (%shadow-staging-bg-keys stg)      (shadow-u64vector-clone (shadow-draft-snapshot-bg-keys snap)))
    (set! (%shadow-staging-bg-next stg)      (shadow-s32vector-clone (shadow-draft-snapshot-bg-next snap)))
    (set! (%shadow-staging-bg-counts stg)    (shadow-u32vector-clone (shadow-draft-snapshot-bg-counts snap)))
    (set! (%shadow-staging-tok->slot stg)    (shadow-hash-clone-eqv (shadow-draft-snapshot-tok->slot snap)))))

;; Dual Publish Gate (`all-finite?` AND `shadow-acc-bp > active-acc-bp`) -> wait-free atomic swap.
(def (%try-publish-staged-locked! (hd : shadow-draft-head)) => :boolean
  (let* ((stg (shadow-draft-head-staging hd))
         (d   (%shadow-staging-latent-dim stg))
         (cap (%shadow-staging-active-cap stg))
         (fp  (shadow-snapshot-footprint-bytes d cap))
         (act (shadow-draft-active-snapshot hd)))
    (cond
      ((fx> fp +shadow-draft-max-bytes+)
       (atomic-fxbox-fetch-add! (shadow-draft-head-holdout-reject-box hd) 1 (memory-order relaxed))
       #f)
      ((or (not (shadow-f64vector-all-finite? (%shadow-staging-w-trans stg)))
           (not (shadow-f64vector-all-finite? (%shadow-staging-proto-vecs stg))))
       (atomic-fxbox-fetch-add! (shadow-draft-head-nan-reject-box hd) 1 (memory-order relaxed))
       (%restore-staging-from-active-locked! hd)
       #f)
      (else
       (let* ((ring (%shadow-staging-holdout-ring stg))
              (hlen (%shadow-staging-holdout-len stg))
              (stg-acc (shadow-eval-holdout-acc-bp
                         d (%shadow-staging-n-active stg)
                         (%shadow-staging-w-trans stg) (%shadow-staging-proto-toks stg)
                         (%shadow-staging-proto-vecs stg) (%shadow-staging-tok->slot stg)
                         (%shadow-staging-bg-keys stg) (%shadow-staging-bg-next stg)
                         (%shadow-staging-bg-counts stg) ring hlen))
              (act-acc (shadow-eval-holdout-acc-bp
                         (shadow-draft-snapshot-latent-dim act) (shadow-draft-snapshot-n-active act)
                         (shadow-draft-snapshot-w-trans act) (shadow-draft-snapshot-proto-toks act)
                         (shadow-draft-snapshot-proto-vecs act) (shadow-draft-snapshot-tok->slot act)
                         (shadow-draft-snapshot-bg-keys act) (shadow-draft-snapshot-bg-next act)
                         (shadow-draft-snapshot-bg-counts act) ring hlen)))
         (if (fx> stg-acc act-acc)
           (let ((next-snap
                  (make-shadow-draft-snapshot
                    (fx+ (shadow-draft-snapshot-gen act) 1) d cap (%shadow-staging-n-active stg)
                    (shadow-f64vector-clone (%shadow-staging-w-trans stg))
                    (shadow-s32vector-clone (%shadow-staging-proto-toks stg))
                    (shadow-f64vector-clone (%shadow-staging-proto-vecs stg))
                    (shadow-u32vector-clone (%shadow-staging-proto-counts stg))
                    (shadow-u64vector-clone (%shadow-staging-bg-keys stg))
                    (shadow-s32vector-clone (%shadow-staging-bg-next stg))
                    (shadow-u32vector-clone (%shadow-staging-bg-counts stg))
                    (shadow-hash-clone-eqv (%shadow-staging-tok->slot stg))
                    stg-acc #t fp)))
             (atomic-box-set! (shadow-draft-head-active-box hd) next-snap (memory-order release))
             (atomic-fxbox-fetch-add! (shadow-draft-head-publish-count-box hd) 1 (memory-order relaxed))
             #t)
           (begin
             (atomic-fxbox-fetch-add! (shadow-draft-head-holdout-reject-box hd) 1 (memory-order relaxed))
             #f)))))))

(def (shadow-draft-try-publish-staged! (hd : shadow-draft-head)) => :boolean
  (with-owned-mutex-wait (shadow-draft-head-stage-mu hd)
    (%try-publish-staged-locked! hd)))

(def (shadow-draft-try-publish-candidate! (hd : shadow-draft-head)
                                          (cand : shadow-draft-snapshot)
                                          (req-bg-uma-pct : :fixnum := +shadow-draft-max-bg-uma-pct+))
  => :boolean
  (shadow-draft-set-bg-uma-pct! hd req-bg-uma-pct)
  (with-owned-mutex-wait (shadow-draft-head-stage-mu hd)
    (let* ((act (shadow-draft-active-snapshot hd))
           (fp  (shadow-draft-snapshot-footprint-bytes cand)))
      (cond
        ((fx> fp +shadow-draft-max-bytes+)
         (atomic-fxbox-fetch-add! (shadow-draft-head-holdout-reject-box hd) 1 (memory-order relaxed))
         #f)
        ((not (shadow-snapshot-all-finite? cand))
         (atomic-fxbox-fetch-add! (shadow-draft-head-nan-reject-box hd) 1 (memory-order relaxed))
         #f)
        ((fx<= (shadow-draft-snapshot-holdout-acc-bp cand)
               (shadow-draft-snapshot-holdout-acc-bp act))
         (atomic-fxbox-fetch-add! (shadow-draft-head-holdout-reject-box hd) 1 (memory-order relaxed))
         #f)
        (else
         (let ((promoted
                (make-shadow-draft-snapshot
                  (fx+ (shadow-draft-snapshot-gen act) 1)
                  (shadow-draft-snapshot-latent-dim cand)
                  (shadow-draft-snapshot-active-cap cand)
                  (shadow-draft-snapshot-n-active cand)
                  (shadow-f64vector-clone (shadow-draft-snapshot-w-trans cand))
                  (shadow-s32vector-clone (shadow-draft-snapshot-proto-toks cand))
                  (shadow-f64vector-clone (shadow-draft-snapshot-proto-vecs cand))
                  (shadow-u32vector-clone (shadow-draft-snapshot-proto-counts cand))
                  (shadow-u64vector-clone (shadow-draft-snapshot-bg-keys cand))
                  (shadow-s32vector-clone (shadow-draft-snapshot-bg-next cand))
                  (shadow-u32vector-clone (shadow-draft-snapshot-bg-counts cand))
                  (shadow-hash-clone-eqv (shadow-draft-snapshot-tok->slot cand))
                  (shadow-draft-snapshot-holdout-acc-bp cand)
                  #t fp)))
           (atomic-box-set! (shadow-draft-head-active-box hd) promoted (memory-order release))
           (atomic-fxbox-fetch-add! (shadow-draft-head-publish-count-box hd) 1 (memory-order relaxed))
           #t))))))

(def (%observe-staged-locked! (hd : shadow-draft-head) (tok : :fixnum) sketch-opt (enforce-quota? : :boolean))
  (let* ((quota (shadow-draft-bg-uma-pct hd))
         (t0    (%now-ms))
         (win   (max 1.0 (fl- t0 (shadow-draft-head-window-t0-ms hd))))
         (duty  (fl/ (fl* 100.0 (shadow-draft-head-distill-ms-acc hd)) win)))
    (if (and enforce-quota? (or (fx<= quota 0) (and (fl> win 50.0) (fl> duty (exact->inexact quota)))))
      (begin
        (atomic-fxbox-fetch-add! (shadow-draft-head-quota-skip-box hd) 1 (memory-order relaxed))
        #f)
      (let* ((stg    (shadow-draft-head-staging hd))
             (d      (%shadow-staging-latent-dim stg))
             (prev   (%shadow-staging-prev-tok stg))
             (cur    (%shadow-staging-cur-tok stg))
             (slot   (%ensure-staging-slot! stg tok))
             (pvecs  (%shadow-staging-proto-vecs stg))
             (pcnts  (%shadow-staging-proto-counts stg))
             (wt     (%shadow-staging-w-trans stg))
             (has-sk? (and (f64vector? sketch-opt) (fx>= (f64vector-length sketch-opt) d)
                           (shadow-f64vector-all-finite? sketch-opt))))
        (when (and (fx>= prev 0) (fx>= cur 0))
          (shadow-bigram-insert! (%shadow-staging-bg-keys stg)
                                 (%shadow-staging-bg-next stg)
                                 (%shadow-staging-bg-counts stg)
                                 prev cur tok))
        (let* ((cnt   (fx+ (u32vector-ref pcnts slot) 1))
               (alpha (flmax 0.12 (fl/ 1.0 (exact->inexact (fxmin cnt 16)))))
               (base  (fx* slot d)))
          (u32vector-set! pcnts slot cnt)
          (when has-sk?
            (do ((j 0 (fx+ j 1))) ((fx>= j d))
              (let ((old (f64vector-ref pvecs (fx+ base j)))
                    (nv  (f64vector-ref sketch-opt j)))
                (f64vector-set! pvecs (fx+ base j)
                                (fl+ (fl* (fl- 1.0 alpha) old) (fl* alpha nv)))))
            (let ((ss (let lp ((j 0) (a 0.0))
                        (if (fx>= j d) a
                          (let ((v (f64vector-ref pvecs (fx+ base j))))
                            (lp (fx+ j 1) (fl+ a (fl* v v))))))))
              (when (fl> ss 1.0e-12)
                (let ((inv (fl/ 1.0 (flsqrt ss))))
                  (do ((j 0 (fx+ j 1))) ((fx>= j d))
                    (f64vector-set! pvecs (fx+ base j)
                                    (fl* (f64vector-ref pvecs (fx+ base j)) inv))))))))
        (when (fx>= cur 0)
          (let* ((ring    (%shadow-staging-holdout-ring stg))
                 (pos     (%shadow-staging-holdout-head stg))
                 (sk-copy (and (%shadow-staging-has-last? stg)
                               (shadow-f64vector-clone (%shadow-staging-last-sketch stg)))))
            (vector-set! ring pos (vector prev cur tok sk-copy))
            (set! (%shadow-staging-holdout-head stg)
                  (fxmodulo (fx+ pos 1) +shadow-draft-holdout-cap+))
            (when (fx< (%shadow-staging-holdout-len stg) +shadow-draft-holdout-cap+)
              (set! (%shadow-staging-holdout-len stg)
                    (fx+ (%shadow-staging-holdout-len stg) 1))))
          (when (and has-sk? (%shadow-staging-has-last? stg))
            (let* ((z-in   (%shadow-staging-z-in stg))
                   (z-pred (%shadow-staging-z-pred stg))
                   (lsk    (%shadow-staging-last-sketch stg))
                   (cslot  (hash-get (%shadow-staging-tok->slot stg) cur))
                   (lr     0.08)
                   (decay  0.002))
              (do ((j 0 (fx+ j 1))) ((fx>= j d))
                (let ((ps (if cslot (f64vector-ref pvecs (fx+ (fx* (:- cslot :fixnum) d) j)) 0.0)))
                  (f64vector-set! z-in j
                                  (if cslot (fl+ (fl* 0.65 (f64vector-ref lsk j)) (fl* 0.35 ps))
                                            (f64vector-ref lsk j)))))
              (shadow-normalize-f64! z-in d)
              (shadow-matvec-f64! wt z-in z-pred d)
              (do ((r 0 (fx+ r 1))) ((fx>= r d))
                (let* ((err (flmax -1.0 (flmin 1.0 (fl- (f64vector-ref sketch-opt r)
                                                        (f64vector-ref z-pred r)))))
                       (row (fx* r d)))
                  (do ((c 0 (fx+ c 1))) ((fx>= c d))
                    (let* ((idx (fx+ row c))
                           (w0  (f64vector-ref wt idx))
                           (w1  (fl+ (fl* (fl- 1.0 decay) w0)
                                     (fl* lr (fl* err (f64vector-ref z-in c))))))
                      (f64vector-set! wt idx w1))))))))
        (set! (%shadow-staging-prev-tok stg) cur)
        (set! (%shadow-staging-cur-tok stg) tok)
        (when has-sk?
          (subf64vector-move! sketch-opt 0 d (%shadow-staging-last-sketch stg) 0)
          (set! (%shadow-staging-has-last? stg) #t))
        (let ((steps (fx+ (%shadow-staging-distill-steps stg) 1)))
          (set! (%shadow-staging-distill-steps stg) steps)
          (when (fx= (fxmodulo steps (shadow-draft-head-auto-publish-every hd)) 0)
            (%try-publish-staged-locked! hd)))
        (let ((dt (max 0.0 (fl- (%now-ms) t0))))
          (set! (shadow-draft-head-distill-ms-acc hd)
                (fl+ (shadow-draft-head-distill-ms-acc hd) dt)))
        #t))))

(def (shadow-draft-observe-sync! (hd : shadow-draft-head) (tok : :fixnum)
                                 (sketch-opt #f) (enforce-quota? : :boolean := #f))
  (with-owned-mutex-wait (shadow-draft-head-stage-mu hd)
    (%observe-staged-locked! hd tok sketch-opt enforce-quota?)))

(def (shadow-draft-propose-with-fork (hd : shadow-draft-head)
                                     (prev-tok : :fixnum) (cur-tok : :fixnum)
                                     (max-depth : :fixnum := 4) (sketch-opt #f))
  (atomic-fxbox-fetch-add! (shadow-draft-head-propose-count-box hd) 1 (memory-order relaxed))
  (let* ((snap  (shadow-draft-active-snapshot hd))
         (d     (shadow-draft-snapshot-latent-dim snap))
         (n-act (shadow-draft-snapshot-n-active snap))
         (wt    (shadow-draft-snapshot-w-trans snap))
         (ptoks (shadow-draft-snapshot-proto-toks snap))
         (pvecs (shadow-draft-snapshot-proto-vecs snap))
         (ht    (shadow-draft-snapshot-tok->slot snap))
         (bgk   (shadow-draft-snapshot-bg-keys snap))
         (bgn   (shadow-draft-snapshot-bg-next snap))
         (bgc   (shadow-draft-snapshot-bg-counts snap))
         (cap   (fxmax 0 (fxmin 16 max-depth))))
    (if (or (fx<= cap 0) (not (shadow-draft-snapshot-finite? snap)))
      (values '() '())
      (let ((z-in   (make-f64vector d 0.0))
            (z-pred (make-f64vector d 0.0))
            (cur-sk (and (f64vector? sketch-opt) (fx>= (f64vector-length sketch-opt) d)
                         (shadow-f64vector-clone sketch-opt))))
        (let lp ((step 0) (p prev-tok) (c cur-tok) (sk cur-sk) (spine '()) (forks '()))
          (if (fx>= step cap)
            (values (reverse spine) (reverse forks))
            (let-values (((t1 t2)
                          (shadow-predict-top2-from-arrays
                            d n-act wt ptoks pvecs ht bgk bgn bgc p c sk z-in z-pred)))
              (if (fx< t1 0)
                (values (reverse spine) (reverse forks))
                (let ((next-forks (if (and (fx>= t2 0) (not (fx= t2 t1)))
                                    (cons (cons step t2) forks) forks)))
                  (lp (fx+ step 1) c t1 (shadow-f64vector-clone z-pred)
                      (cons t1 spine) next-forks))))))))))

(def (shadow-draft-propose (hd : shadow-draft-head) (prev-tok : :fixnum) (cur-tok : :fixnum)
                           (max-depth : :fixnum := 4) (sketch-opt #f))
  (let-values (((spine _forks)
                (shadow-draft-propose-with-fork hd prev-tok cur-tok max-depth sketch-opt)))
    spine))

(def (shadow-draft-verify-zero-ulp (exact-score-fn : :procedure)
                                   (target-tok : :fixnum) (draft-tok : :fixnum))
  => :fixnum
  (if (and (fx>= draft-tok 0)
           (= (exact-score-fn draft-tok) (exact-score-fn target-tok)))
    draft-tok
    target-tok))

(def (%ensure-distill-actor-locked! (hd : shadow-draft-head))
  (when (and (fx= (atomic-fxbox-ref (shadow-draft-head-closed-box hd) (memory-order acquire)) 0)
             (not (shadow-draft-head-actor-thread hd)))
    (let ((ch (make-channel +shadow-actor-mailbox-cap+)))
      (set! (shadow-draft-head-actor-ch hd) ch)
      (set! (shadow-draft-head-actor-thread hd)
            (thread-start!
              (make-thread
                (lambda ()
                  (let lp ()
                    (let ((msg (channel-get ch)))
                      (unless (eof-object? msg)
                        (cond
                          ((and (pair? msg) (eq? (car msg) 'flush))
                           (completion-try-post! (cdr msg) #t))
                          ((vector? msg)
                           (with-catch void
                             (lambda ()
                               (with-owned-mutex-wait (shadow-draft-head-stage-mu hd)
                                 (%observe-staged-locked!
                                   hd (vector-ref msg 0) (vector-ref msg 1) (vector-ref msg 2)))))))
                        (lp)))))
                'shadow-draft-distill-actor
                (make-detached-thread-group 'shadow-draft-distill-actor)))))))

(def (shadow-draft-enqueue-observation! (hd : shadow-draft-head) (tok : :fixnum)
                                        (sketch-opt #f) (enforce-quota? : :boolean := #t))
  => :boolean
  (if (not (fx= (atomic-fxbox-ref (shadow-draft-head-closed-box hd) (memory-order acquire)) 0))
    #f
    (let ((ch (with-owned-mutex-wait (shadow-draft-head-stage-mu hd)
                (if (not (fx= (atomic-fxbox-ref (shadow-draft-head-closed-box hd) (memory-order acquire)) 0))
                  #f
                  (begin
                    (%ensure-distill-actor-locked! hd)
                    (shadow-draft-head-actor-ch hd))))))
      (if (not ch)
        #f
        (let ((sk-copy (and (f64vector? sketch-opt) (shadow-f64vector-clone sketch-opt))))
          (if (channel-try-put ch (vector tok sk-copy enforce-quota?))
            #t
            (begin
              (atomic-fxbox-fetch-add! (shadow-draft-head-actor-drop-box hd) 1 (memory-order relaxed))
              #f)))))))

(def (shadow-draft-flush-actor! (hd : shadow-draft-head)) => :boolean
  (let ((ch (with-owned-mutex-wait (shadow-draft-head-stage-mu hd)
              (shadow-draft-head-actor-ch hd))))
    (if (not ch)
      #t
      (let ((comp (make-completion 'shadow-draft-flush)))
        (with-catch (lambda (_) #f)
          (lambda ()
            (channel-put ch (cons 'flush comp))
            (completion-wait! comp)
            #t))))))

(def (shadow-draft-close! (hd : shadow-draft-head))
  (atomic-fxbox-set! (shadow-draft-head-closed-box hd) 1 (memory-order release))
  (let ((act (with-owned-mutex-wait (shadow-draft-head-stage-mu hd)
               (let ((t  (shadow-draft-head-actor-thread hd))
                     (ch (shadow-draft-head-actor-ch hd)))
                 (set! (shadow-draft-head-actor-thread hd) #f)
                 (set! (shadow-draft-head-actor-ch hd) #f)
                 (when ch (channel-close ch))
                 t))))
    (when act
      (with-catch void (lambda () (thread-join! act)))))
  hd)

(def (shadow-draft-telemetry (hd : shadow-draft-head))
  (let ((snap (shadow-draft-active-snapshot hd)))
    (hash ("active_gen"        (shadow-draft-snapshot-gen snap))
          ("active_accept_bp"  (shadow-draft-snapshot-holdout-acc-bp snap))
          ("active_finite"     (shadow-draft-snapshot-finite? snap))
          ("footprint_bytes"   (shadow-draft-snapshot-footprint-bytes snap))
          ("max_bytes"         +shadow-draft-max-bytes+)
          ("bg_uma_pct"        (shadow-draft-bg-uma-pct hd))
          ("gpu_uma_share_pct" (fx- 100 (shadow-draft-bg-uma-pct hd)))
          ("publishes"         (atomic-fxbox-ref (shadow-draft-head-publish-count-box hd) (memory-order acquire)))
          ("nan_rejects"       (atomic-fxbox-ref (shadow-draft-head-nan-reject-box hd) (memory-order acquire)))
          ("holdout_rejects"   (atomic-fxbox-ref (shadow-draft-head-holdout-reject-box hd) (memory-order acquire)))
          ("quota_skips"       (atomic-fxbox-ref (shadow-draft-head-quota-skip-box hd) (memory-order acquire)))
          ("proposals"         (atomic-fxbox-ref (shadow-draft-head-propose-count-box hd) (memory-order acquire)))
          ("actor_drops"       (atomic-fxbox-ref (shadow-draft-head-actor-drop-box hd) (memory-order acquire))))))

(.def (ShadowDraftHeadBase. self [AlgorithmEngineBase.])
  feature-name:        'shadow-draft-head
  implementation-name: 'double-buffered-shadow-draft-head-and-spine-first-moe-tree-shaper
  zero-ulp-exact?:     #t
  max-bytes:           +shadow-draft-max-bytes+
  max-bg-uma-pct:      +shadow-draft-max-bg-uma-pct+
  moe-union-budget:    +moe-spine-default-union-budget+
  create-head:         create-shadow-draft-head
  create-shaper:       create-moe-spine-shaper
  reset!:              shadow-draft-reset!
  observe-sync!:       shadow-draft-observe-sync!
  enqueue!:            shadow-draft-enqueue-observation!
  try-publish!:        shadow-draft-try-publish-staged!
  propose:             shadow-draft-propose
  propose-with-fork:   shadow-draft-propose-with-fork
  shape-tree!:         moe-spine-shape-tree!
  verify-zero-ulp:     shadow-draft-verify-zero-ulp
  close!:              shadow-draft-close!
  telemetry:           shadow-draft-telemetry)
