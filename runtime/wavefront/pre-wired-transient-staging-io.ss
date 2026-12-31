;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-2 Shared Transient Staging Ring DMA, Async `F_NOCACHE` Lookahead,
;;; `L -> L+1` `MADV_WILLNEED` Pre-Advisor, & Decode Affinity Prewarm
;;; (`runtime/wavefront/pre-wired-transient-staging-io.ss`).

(import :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
        :tao3k/kontinuum/std/lease/holographic-branch-corouting-closure
        (only-in :tao3k/kontinuum/std/lease/actor-staging-dispatch-law
                 actor-staging-worker-fanout actor-staging-copy-inner-stripes
                 actor-staging-direct-nocache-vm-map-free?
                 +actor-staging-nvme-stripe-bytes+ actor-staging-stripe-count
                 staging-ring-hit-admissible?
                 +staging-ring-max-credits+
                 staging-ring-credit-inc
                 staging-ring-credit-decay
                 staging-ring-second-chance-action-with-inflight
                 staging-ring-lookahead-async-safe?)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability
                 host-os-port-processor-count)
        (only-in "./actor-staging-overlap.ss" actor-staging-overlap-dispatch!)
        "device-program.ss"
        "expert-slab-hot-reload.ss"
        "lumi-nocache-slab.ss"
        "pre-wired-transient-staging-core.ss")

(export
  pre-wired-transient-launch-async-lookahead!
  pre-wired-transient-reap-async-lookahead!
  pre-wired-transient-stage-chunk!
  pre-wired-transient-mark-stage-submitted!
  pre-wired-transient-advise-next-layer!
  pre-wired-transient-collect-next-layer-advises!
  pre-wired-transient-snapshot-affinity
  pre-wired-transient-prewarm-affinity!)

(declare (block) (standard-bindings) (extended-bindings))

;; Synchronize `O(1)` Tier-2 reverse map `ring-le2s` on slot replacement (`0 B` extra GPU RAM).
(def (%stg-t2-replace-map!
       (rlayer : :s32vector) (reid : :s32vector) (rcred : :s32vector) (rle2s : :vector)
       (slot : :fixnum) (new-li : :fixnum) (new-eid : :fixnum)) => :void
  (def ol (s32vector-ref rlayer slot))
  (def oe (s32vector-ref reid slot))
  (def nl (vector-length rle2s))
  (when (and (fx>= ol 0) (fx< ol nl) (fx>= oe 0))
    (let (ov (:- (vector-ref rle2s ol) :s32vector))
      (when (and (fx< oe (s32vector-length ov)) (fx= (s32vector-ref ov oe) slot))
        (s32vector-set! ov oe -1))))
  (s32vector-set! rlayer slot new-li)
  (s32vector-set! reid slot new-eid)
  (s32vector-set! rcred slot 0)
  (when (and (fx>= new-li 0) (fx< new-li nl) (fx>= new-eid 0))
    (let (nv (:- (vector-ref rle2s new-li) :s32vector))
      (when (fx< new-eid (s32vector-length nv))
        (s32vector-set! nv new-eid slot))))
  (void))

(def (%make-lslab-surge-hooks lslab ind prog)
  (values
    (and (lumi-nocache-slab? lslab)
         (lambda (l e) (lumi-nocache-slab-lookup-surge-slot lslab l e)))
    (and (lumi-nocache-slab? lslab) ind
         (lambda (l e)
           (let ((q2s (lumi-nocache-slab-lookup-q2-surge-slot lslab l e)))
             (if (fx>= q2s 0)
               (let-values (((ga _ua da) (lumi-nocache-slab-q2-surge-slot-gpu-addrs lslab l q2s)))
                 (expert-slab-ind-sync-bind-surge-u64! ind prog l e ga da)
                 #t)
               #f))))))

;; Reap completed (or `target-li`-matching) decoupled async `F_NOCACHE` lookahead DMA tickets.
(def (pre-wired-transient-reap-async-lookahead!
       (stg : pre-wired-transient-staging)
       (pool-opt : :t := #f)
       (target-li : :fixnum := -1)) => :fixnum
  (using (s stg :- pre-wired-transient-staging)
    (def n (vector-length s.pending-la-entries))
    (def reaped 0)
    (let-values (((sg-fn q2-rf) (%make-lslab-surge-hooks s.lumi-slab s.ind-table s.prog)))
      (do ((j 0 (fx+ j 1))) ((fx>= j n) reaped)
        (let (ent (vector-ref s.pending-la-entries j))
          (when (vector? ent)
            (let* ((slot (:- (vector-ref ent 0) :fixnum))
                   (tli  (:- (vector-ref ent 1) :fixnum))
                   (te   (:- (vector-ref ent 2) :fixnum))
                   (tks  (vector-ref ent 3))
                   (nt   (:- (vector-ref ent 4) :fixnum))
                   (done?
                     (if (and (fx>= target-li 0) (fx= tli target-li))
                       (let (rc (gpu-prog-await-async-io-tickets! s.prog tks nt))
                         (when (not (fx= rc 0))
                           (error "pre-wired-transient-reap-async-lookahead!: async lookahead failed" tli te rc))
                         #t)
                       (let (pr (gpu-prog-poll-async-io-tickets! s.prog tks nt))
                         (when (fx< pr 0)
                           (error "pre-wired-transient-reap-async-lookahead!: async lookahead poll error" tli te pr))
                         (fx= pr 0)))))
              (when done?
                (u8vector-set! s.ring-slot-inflight slot 0)
                (vector-set! s.pending-la-entries j #f)
                (when (and pool-opt s.ind-table)
                  (expert-slab-ind-t2-bind-slot! s.ind-table s.prog pool-opt slot tli te sg-fn q2-rf))
                (set! s.async-la-reaped (fx+ s.async-la-reaped 1))
                (set! reaped (fx+ reaped 1))))))))))

;; Launch non-blocking decoupled async `F_NOCACHE` pre-staging for predicted cold experts of `nli`.
(def (pre-wired-transient-launch-async-lookahead!
       (stg : pre-wired-transient-staging) (pool : pre-wired-pool-state)
       (cur-li : :fixnum) (nli : :fixnum) (cand-eids : :list) (completed-epoch : :fixnum)
       (gu-base-off : :integer) (dn-base-off : :integer)
       (up-buf : :fixnum := -1) (up-base-off : :integer := 0)
       (up-stride : :integer := 0) (up-fstride : :integer := 0)
       (max-k : :fixnum := 2) (extra-t2-unbind-fn : :t := #f)) => :fixnum
  (using (s stg :- pre-wired-transient-staging)
    (if (or (null? cand-eids) (fx<= max-k 0) (fx< nli 0)
            (fx>= nli s.n-layers) (not s.cold-dontneed?))
      0
      (let ()
        (def fgs    (pre-wired-transient-layer-gu-stride stg nli))
        (def fds    (pre-wired-transient-layer-dn-stride stg nli))
        (def rle2-n (:- (vector-ref s.ring-le2s nli) :s32vector))
        (def has-up? (and (fx>= up-buf 0) (> up-stride 0) (> up-fstride 0)))
        (def st-sz  +actor-staging-nvme-stripe-bytes+)
        (def ng     (actor-staging-stripe-count fgs st-sz))
        (def nu     (if has-up? (actor-staging-stripe-count up-fstride st-sz) 0))
        (def nd     (actor-staging-stripe-count fds st-sz))
        (def hand   s.ring-clock-hand)
        (def issued 0)
        (let-values (((sg-fn q2-rf) (%make-lslab-surge-hooks s.lumi-slab s.ind-table s.prog)))
          (let lp ((xs cand-eids))
            (when (and (pair? xs) (fx< issued max-k))
              (let* ((e (:- (car xs) :fixnum))
                     (pla-idx (let flp ((j 0))
                                (cond ((fx>= j (vector-length s.pending-la-entries)) -1)
                                      ((not (vector-ref s.pending-la-entries j)) j)
                                      (else (flp (fx+ j 1)))))))
                (when (and (fx>= pla-idx 0) (fx>= e 0) (fx< e s.n-experts)
                           (fx< (pre-wired-pool-lookup-slot pool nli e) 0)
                           (fx< (lumi-nocache-slab-lookup-surge-slot s.lumi-slab nli e) 0)
                           (fx< (s32vector-ref rle2-n e) 0))
                  (let scan ((tries 0) (cur hand))
                    (when (fx< tries s.stage-cap)
                      (if (staging-ring-lookahead-async-safe?
                            #f (not (fx= (u8vector-ref s.ring-slot-inflight cur) 0))
                            (s32vector-ref s.ring-slot-gpu-ep cur) completed-epoch
                            (s32vector-ref s.ring-slot-layer cur) cur-li
                            (s32vector-ref s.ring-slot-credits cur))
                        (let ((tks (make-s32vector (fxmax 1 (fx+ ng (fx+ nu nd))) -1))
                              (n-tks 0))
                          (when s.ind-table
                            (expert-slab-ind-t2-unbind-slot! s.ind-table s.prog pool cur sg-fn q2-rf))
                          (when (procedure? extra-t2-unbind-fn) (extra-t2-unbind-fn cur))
                          (u8vector-set! s.ring-slot-inflight cur 1)
                          (%stg-t2-replace-map! s.ring-slot-layer s.ring-slot-eid s.ring-slot-credits s.ring-le2s cur nli e)
                          (set! n-tks (gpu-prog-copy-mmap-stripes-async! s.prog s.mmap-idx (+ gu-base-off (* e fgs)) s.stage-gu-buf (* cur s.gu-stride) fgs tks n-tks st-sz))
                          (when has-up?
                            (set! n-tks (gpu-prog-copy-mmap-stripes-async! s.prog s.mmap-idx (+ up-base-off (* e up-fstride)) up-buf (* cur up-stride) up-fstride tks n-tks st-sz)))
                          (set! n-tks (gpu-prog-copy-mmap-stripes-async! s.prog s.mmap-idx (+ dn-base-off (* e fds)) s.stage-dn-buf (* cur s.dn-stride) fds tks n-tks st-sz))
                          (vector-set! s.pending-la-entries pla-idx (vector cur nli e tks n-tks))
                          (set! hand (fxremainder (fx+ cur 1) s.stage-cap))
                          (set! issued (fx+ issued 1))
                          (set! s.async-la-launched (fx+ s.async-la-launched 1)))
                        (scan (fx+ tries 1) (fxremainder (fx+ cur 1) s.stage-cap)))))))
              (lp (cdr xs))))
          (set! s.ring-clock-hand hand)
          issued)))))

;; Stage `<= stage-cap` transient cold experts into the cross-layer Tier-2 shared
;; staging ring with `O(1)` L2 ring hits, bounded second-chance LFU credits,
;; 3-domain QSBR WAR safety, direct `e2addr` binding, and async `F_NOCACHE` DMA.
(def (pre-wired-transient-stage-chunk!
       (stg : pre-wired-transient-staging)
       (gu-base-off : :integer) (dn-base-off : :integer)
       (chunk-eids : :list) (completed-epoch : :fixnum)
       layer-idx: (layer-idx : :fixnum := -1)
       pool-opt:  (pool-opt : :t := #f)) => :s32vector
  (using (s stg :- pre-wired-transient-staging)
    (def fgs (if (fx>= layer-idx 0) (pre-wired-transient-layer-gu-stride stg layer-idx) s.gu-stride))
    (def fds (if (fx>= layer-idx 0) (pre-wired-transient-layer-dn-stride stg layer-idx) s.dn-stride))
    (def sc  s.stage-cap)
    (def cnt (length chunk-eids))
    (when (fx> cnt sc)
      (error "pre-wired-transient-stage-chunk!: BE-1b staging overflow" cnt sc))
    (pre-wired-transient-reap-async-lookahead! stg pool-opt layer-idx)
    (do ((e 0 (fx+ e 1))) ((fx>= e s.n-experts)) (s32vector-set! s.stage-e2s e -1))
    (set! s.ring-used-cnt 0)
    (when (fx> cnt 0)
      (let ()
        (def rle2s-li (and (fx>= layer-idx 0) (fx< layer-idx (vector-length s.ring-le2s))
                           (:- (vector-ref s.ring-le2s layer-idx) :s32vector)))
        (def pinned   (make-u8vector sc 0))
        (def used-n   0)
        (def miss-e   (make-s32vector cnt 0))
        (def miss-s   (make-s32vector cnt 0))
        (def miss-n   0)
        (def hit-n    0)
        (let-values (((sg-fn q2-rf) (%make-lslab-surge-hooks s.lumi-slab s.ind-table s.prog)))
          (for-each
            (lambda (e-raw)
              (def e (:- e-raw :fixnum))
              (def sl (if (and rle2s-li (fx>= e 0) (fx< e (s32vector-length rle2s-li)))
                        (s32vector-ref rle2s-li e) -1))
              (if (and (fx>= sl 0) (fx< sl sc)
                       (fx= (u8vector-ref pinned sl) 0)
                       (fx= (u8vector-ref s.ring-slot-inflight sl) 0)
                       (staging-ring-hit-admissible?
                         (s32vector-ref s.ring-slot-layer sl) (s32vector-ref s.ring-slot-eid sl) layer-idx e))
                (begin
                  (u8vector-set! pinned sl 1)
                  (s32vector-set! s.ring-slot-credits sl
                    (staging-ring-credit-inc (s32vector-ref s.ring-slot-credits sl) +staging-ring-max-credits+))
                  (s32vector-set! s.stage-e2s e sl)
                  (s32vector-set! s.ring-used-slots used-n sl)
                  (when (and pool-opt s.ind-table)
                    (expert-slab-ind-t2-bind-slot! s.ind-table s.prog pool-opt sl layer-idx e sg-fn q2-rf))
                  (set! used-n (fx+ used-n 1))
                  (set! hit-n (fx+ hit-n 1)))
                (begin
                  (s32vector-set! miss-e miss-n e)
                  (set! miss-n (fx+ miss-n 1)))))
            chunk-eids)
          (when (fx> hit-n 0) (set! s.stage-ring-hits (fx+ s.stage-ring-hits hit-n)))
          (let ((hand s.ring-clock-hand))
            (def (claim-slot! mi-i e slot)
              (when (and pool-opt s.ind-table)
                (expert-slab-ind-t2-unbind-slot! s.ind-table s.prog pool-opt slot sg-fn q2-rf))
              (u8vector-set! pinned slot 1)
              (%stg-t2-replace-map! s.ring-slot-layer s.ring-slot-eid s.ring-slot-credits s.ring-le2s slot layer-idx e)
              (s32vector-set! s.stage-e2s e slot)
              (s32vector-set! miss-s mi-i slot)
              (s32vector-set! s.ring-used-slots used-n slot)
              (set! used-n (fx+ used-n 1))
              (set! hand (fxremainder (fx+ slot 1) sc)))
            (do ((mi-i 0 (fx+ mi-i 1))) ((fx>= mi-i miss-n))
              (let (e (s32vector-ref miss-e mi-i))
                (let scan ((tries 0) (cur hand) (best-fb -1) (best-cr 999))
                  (if (fx>= tries sc)
                    (if (fx< best-fb 0)
                      (error "pre-wired-transient-stage-chunk!: staging ring WAR race" miss-n sc completed-epoch)
                      (claim-slot! mi-i e best-fb))
                    (let* ((cr  (s32vector-ref s.ring-slot-credits cur))
                           (act (staging-ring-second-chance-action-with-inflight
                                  (not (fx= (u8vector-ref pinned cur) 0))
                                  (not (fx= (u8vector-ref s.ring-slot-inflight cur) 0))
                                  (s32vector-ref s.ring-slot-gpu-ep cur) completed-epoch cr)))
                      (cond
                        ((eq? act 'evict) (claim-slot! mi-i e cur))
                        ((eq? act 'decay)
                         (let (ncr (staging-ring-credit-decay cr))
                           (s32vector-set! s.ring-slot-credits cur ncr)
                           (if (fx< ncr best-cr)
                             (scan (fx+ tries 1) (fxremainder (fx+ cur 1) sc) cur ncr)
                             (scan (fx+ tries 1) (fxremainder (fx+ cur 1) sc) best-fb best-cr))))
                        (else (scan (fx+ tries 1) (fxremainder (fx+ cur 1) sc) best-fb best-cr))))))))
            (set! s.ring-clock-hand hand))
          (set! s.ring-used-cnt used-n)
          (when (fx> miss-n 0)
            (let ((ev? (or (fx> cnt 8) s.cold-dontneed?)))
              (if (actor-staging-direct-nocache-vm-map-free? ev? #t)
                (let* ((st-sz +actor-staging-nvme-stripe-bytes+)
                       (ng    (actor-staging-stripe-count fgs st-sz))
                       (nd    (actor-staging-stripe-count fds st-sz))
                       (tks   (make-s32vector (fxmax 1 (fx* miss-n (fx+ ng nd))) -1))
                       (n-tks 0))
                  (do ((i 0 (fx+ i 1))) ((fx>= i miss-n))
                    (let ((e (s32vector-ref miss-e i)) (sl (s32vector-ref miss-s i)))
                      (set! n-tks (gpu-prog-copy-mmap-stripes-async! s.prog s.mmap-idx (+ gu-base-off (* e fgs)) s.stage-gu-buf (* sl s.gu-stride) fgs tks n-tks st-sz))
                      (set! n-tks (gpu-prog-copy-mmap-stripes-async! s.prog s.mmap-idx (+ dn-base-off (* e fds)) s.stage-dn-buf (* sl s.dn-stride) fds tks n-tks st-sz))))
                  (when (fx> n-tks 0)
                    (let (arc (gpu-prog-await-async-io-tickets! s.prog tks n-tks))
                      (unless (fx= arc 0)
                        (error "pre-wired-transient-stage-chunk!: async direct staging failed" layer-idx n-tks arc)))))
                (let* ((procs   (fxmax 1 (host-os-port-processor-count)))
                       (stripes (actor-staging-copy-inner-stripes (max fgs fds)))
                       (eff-w   (actor-staging-worker-fanout miss-n procs stripes ev?)))
                  (actor-staging-overlap-dispatch!
                    #f miss-n
                    (lambda (_tid _scratch lo hi)
                      (do ((i lo (fx+ i 1))) ((fx>= i hi))
                        (let* ((e (s32vector-ref miss-e i)) (sl (s32vector-ref miss-s i))
                               (rc1 (gpu-prog-copy-mmap-to-buf! s.prog s.mmap-idx (+ gu-base-off (* e fgs)) s.stage-gu-buf (* sl s.gu-stride) fgs ev?))
                               (rc2 (gpu-prog-copy-mmap-to-buf! s.prog s.mmap-idx (+ dn-base-off (* e fds)) s.stage-dn-buf (* sl s.dn-stride) fds ev?)))
                          (when (or (not (fx= rc1 0)) (not (fx= rc2 0)))
                            (error "pre-wired-transient-stage-chunk!: mmap-to-buf staging copy failed" e sl rc1 rc2)))))
                    ev? eff-workers: eff-w)))
              (when (and pool-opt s.ind-table)
                (do ((i 0 (fx+ i 1))) ((fx>= i miss-n))
                  (expert-slab-ind-t2-bind-slot!
                    s.ind-table s.prog pool-opt (s32vector-ref miss-s i) layer-idx (s32vector-ref miss-e i) sg-fn q2-rf)))
              (set! s.stage-copies (fx+ s.stage-copies miss-n)))))))
    s.stage-e2s))

(def (pre-wired-transient-mark-stage-submitted!
       (stg : pre-wired-transient-staging) (submit-ep : :fixnum)) => :void
  (using (s stg :- pre-wired-transient-staging)
    (when (fx> submit-ep s.last-stage-gpu-ep) (set! s.last-stage-gpu-ep submit-ep))
    (when (fx> s.ring-used-cnt 0)
      (do ((i 0 (fx+ i 1))) ((fx>= i s.ring-used-cnt))
        (let (sl (s32vector-ref s.ring-used-slots i))
          (when (and (fx>= sl 0) (fx< sl (s32vector-length s.ring-slot-gpu-ep))
                     (fx> submit-ep (s32vector-ref s.ring-slot-gpu-ep sl)))
            (s32vector-set! s.ring-slot-gpu-ep sl submit-ep))))
      (set! s.ring-used-cnt 0)))
  (void))

;; Non-blocking `L -> L+1` bounded `MADV_WILLNEED` pre-advisor (`<= prefetch-k`, `0` evictions).
(def (pre-wired-transient-advise-next-layer!
       (stg : pre-wired-transient-staging) (pool : pre-wired-pool-state)
       (li : :fixnum) (top1-eid : :fixnum)
       (next-gu-path : :string) (next-gu-base : :integer)
       (next-dn-path : :string) (next-dn-base : :integer)
       (extra-advise-fn #f)) => :fixnum
  (using (s stg :- pre-wired-transient-staging)
    (def nli   (fx+ li 1))
    (def gs    (pre-wired-transient-layer-gu-stride stg nli))
    (def ds    (pre-wired-transient-layer-dn-stride stg nli))
    (def preds (if (and (fx>= top1-eid 0) (fx< nli s.n-layers))
                 (pre-wired-pool-corouter-predict pool li top1-eid) []))
    (let lp ((xs preds) (issued 0))
      (if (or (null? xs) (fx>= issued s.prefetch-k))
        issued
        (let* ((e (:- (car xs) :fixnum)) (idx (fx+ (fx* nli s.n-experts) e)))
          (if (or (fx>= (pre-wired-pool-lookup-slot pool nli e) 0)
                  (and (fx>= idx 0) (fx< idx (u8vector-length s.advised-seen-u8))
                       (not (fx= (u8vector-ref s.advised-seen-u8 idx) 0))))
            (lp (cdr xs) issued)
            (begin
              (when (and (fx>= idx 0) (fx< idx (u8vector-length s.advised-seen-u8)))
                (u8vector-set! s.advised-seen-u8 idx 1))
              (gpu-prog-advise-file-range! s.prog next-gu-path (+ next-gu-base (* e gs)) gs)
              (gpu-prog-advise-file-range! s.prog next-dn-path (+ next-dn-base (* e ds)) ds)
              (when extra-advise-fn (extra-advise-fn nli e))
              (set! s.madvise-prefetches (fx+ s.madvise-prefetches 1))
              (lp (cdr xs) (fx+ issued 1)))))))))

;; Pure single-threaded collector returning immutable `#(path off len)` advise descriptors.
(def (pre-wired-transient-collect-next-layer-advises!
       (stg : pre-wired-transient-staging) (pool : pre-wired-pool-state)
       (li : :fixnum) (top1-eid : :fixnum)
       (next-gu-path : :string) (next-gu-base : :integer)
       (next-dn-path : :string) (next-dn-base : :integer)
       (next-up-path : :t := #f) (next-up-base : :integer := 0)
       (next-up-stride : :integer := 0)) => :list
  (using (s stg :- pre-wired-transient-staging)
    (def nli     (fx+ li 1))
    (def gs      (pre-wired-transient-layer-gu-stride stg nli))
    (def ds      (pre-wired-transient-layer-dn-stride stg nli))
    (def preds   (if (and (fx>= top1-eid 0) (fx< nli s.n-layers))
                   (pre-wired-pool-corouter-predict pool li top1-eid) []))
    (def has-up? (and (string? next-up-path)
                      (fx> (string-length (:- next-up-path :string)) 0)
                      (> next-up-stride 0)))
    (let lp ((xs preds) (issued 0) (acc []))
      (if (or (null? xs) (fx>= issued s.prefetch-k))
        (reverse acc)
        (let* ((e (:- (car xs) :fixnum)) (idx (fx+ (fx* nli s.n-experts) e)))
          (if (or (fx>= (pre-wired-pool-lookup-slot pool nli e) 0)
                  (and (fx>= idx 0) (fx< idx (u8vector-length s.advised-seen-u8))
                       (not (fx= (u8vector-ref s.advised-seen-u8 idx) 0))))
            (lp (cdr xs) issued acc)
            (begin
              (when (and (fx>= idx 0) (fx< idx (u8vector-length s.advised-seen-u8)))
                (u8vector-set! s.advised-seen-u8 idx 1))
              (set! s.madvise-prefetches (fx+ s.madvise-prefetches 1))
              (let* ((a1 (cons (vector next-gu-path (+ next-gu-base (* e gs)) gs) acc))
                     (a2 (cons (vector next-dn-path (+ next-dn-base (* e ds)) ds) a1))
                     (a3 (if has-up?
                           (cons (vector (:- next-up-path :string)
                                         (+ next-up-base (* e next-up-stride)) next-up-stride) a2)
                           a2)))
                (lp (cdr xs) (fx+ issued 1) a3)))))))))

;; Capture compact Top-K decode-affinity expert signature per layer (`<= 8` / layer).
(def (pre-wired-transient-snapshot-affinity
       (stg : pre-wired-transient-staging) (pool : pre-wired-pool-state)) => :vector
  (using (s stg :- pre-wired-transient-staging)
    (def out (make-vector s.n-layers []))
    (do ((li 0 (fx+ li 1))) ((fx>= li s.n-layers) out)
      (let ((gfreq (:- (vector-ref s.ghost-freq-vec li) :s32vector))
            (wtc   (:- (vector-ref s.wave-touch-cnt-vec li) :s32vector))
            (pairs []))
        (do ((e 0 (fx+ e 1))) ((fx>= e s.n-experts))
          (let (w (fx+ (s32vector-ref gfreq e) (fx* 4 (s32vector-ref wtc e))))
            (when (and (fx> w 0) (fx< (pre-wired-pool-lookup-slot pool li e) 0))
              (set! pairs (cons (cons e w) pairs)))))
        (vector-set! out li
          (hc-affinity-trim-topk (map car (pre-wired-transient-sort-freq-desc pairs))
                                 +hc-affinity-topk-per-layer+))))))

;; Non-blocking early-layer (`0..3`, `<= 2` experts/layer) page-cache pre-warming.
(def (pre-wired-transient-prewarm-affinity!
       (stg : pre-wired-transient-staging) (pool : pre-wired-pool-state)
       (gu-paths : :vector) (gu-bases : :vector)
       (dn-paths : :vector) (dn-bases : :vector)
       (affinity-vec : :vector) (extra-advise-fn #f)) => :fixnum
  (using (s stg :- pre-wired-transient-staging)
    (def nl  (fxmin 4 (fxmin s.n-layers (vector-length affinity-vec))))
    (def tot 0)
    (do ((li 0 (fx+ li 1))) ((fx>= li nl) tot)
      (let ((gp (:- (vector-ref gu-paths li) :string))
            (gb (:- (vector-ref gu-bases li) :integer))
            (dp (:- (vector-ref dn-paths li) :string))
            (db (:- (vector-ref dn-bases li) :integer))
            (gs (pre-wired-transient-layer-gu-stride stg li))
            (ds (pre-wired-transient-layer-dn-stride stg li)))
        (for-each
          (lambda (e)
            (when (fx< (pre-wired-pool-lookup-slot pool li e) 0)
              (gpu-prog-advise-file-range! s.prog gp (+ gb (* e gs)) gs)
              (gpu-prog-advise-file-range! s.prog dp (+ db (* e ds)) ds)
              (when extra-advise-fn (extra-advise-fn li e))
              (set! tot (fx+ tot 1))
              (set! s.hc-affinity-advises (fx+ s.hc-affinity-advises 1))))
          (hc-affinity-trim-topk (:- (vector-ref affinity-vec li) :list) 2))))))
