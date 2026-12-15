;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-FFI Lock-Free SRFI-230 Seqlock Lineage-Shared Speculative Trajectory
;;; Drafter & Single-Authority Session Engine (`std/algorithms/lineage-pool.ss`).
;;;
;;; Combines:
;;;   - Dual-fenced lock-free SRFI-230 Seqlock single-branch proposer
;;;     (`lineage-pool-propose-ngram!`, `lineage-pool-propose-vsync!`, `lineage-pool-propose-ex!`)
;;;   - Caller-reusable zero-alloc multi-branch tree drafting (`lineage-pool-make-scratch`,
;;;     `lineage-pool-propose-tree-scratch!`)
;;;   - Authoritative per-request trajectory session ledger (`lineage-pool-session.ss`)
;;;   - Tracked CLOS-MOP serving-regime specialization on `LineagePoolDrafter.`.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        (only-in :tao3k/kontinuum/std/algorithms/pareto-overlap-model vsync-tree-width-clamp)
        "./lineage-pool-core.ss"
        "./lineage-pool-session.ss")

(export LineagePoolDrafter.
        lineage-pool?
        lineage-pool-create
        lineage-pool-closed?
        lineage-pool-close!
        lineage-pool-policy-epoch
        lineage-pool-make-scratch
        lineage-pool-clear-all!
        lineage-pool-evict!
        lineage-pool-append!
        lineage-pool-propose-ex!
        lineage-pool-propose-ngram!
        lineage-pool-propose-tree!
        lineage-pool-propose-tree-scratch!
        lineage-pool-propose-vsync!
        lineage-pool-hits
        lineage-pool-appends
        lineage-pool-active-lineages
        lineage-pool-link-parent!
        lineage-pool-quarantine!
        lineage-pool-quarantined?
        lineage-pool-ancestors
        lineage-pool-ascent-facts
        spec-propose-ngram!
        spec-propose-tree!
        +lp-default-stream-stride+
        (struct-out spec-phase-ctrl)
        (struct-out req-hist-buf)
        (struct-out lineage-session-ledger)
        lineage-session-create
        lineage-session-pool
        lineage-session-closed?
        lineage-session-close!
        lineage-session-clear-all!
        lineage-session-metrics
        lineage-session-active-requests
        lineage-session-get-or-init-spec-ctrl!
        lineage-session-take-spec-ctrl!
        lineage-session-mark-disable-draft!
        lineage-session-draft-disabled?
        lineage-session-cleanup-draft-flag!
        lineage-session-cleanup-hist!
        lineage-session-sync-history-s32!
        lineage-session-publish-stream-chunk!
        lineage-session-publish-trajectory!
        lineage-session-publish-recent-slice!
        lineage-session-publish-prompt-gen-seam!
        lineage-session-cleanup-request!
        salt-lineage-key-with-producer
        fnv64-chain
        structural-trigger-piece?
        hard-json-anchor-piece?)

(def (%lp-cand-copy-src! (dst : :s32vector) (src : :s32vector) (src-off : :fixnum) (cnt : :fixnum))
  (let lp ((k 0))
    (when (fx< k cnt)
      (s32vector-set! dst k (s32vector-ref src (fx+ src-off k)))
      (lp (fx+ k 1)))))

(def (%lp-insert-cand! cands count-box (max-b : :fixnum)
                       (mlen : :fixnum) (dlen0 : :fixnum) (from-pool : :fixnum)
                       (src : :s32vector) (src-off : :fixnum))
  (let ((dlen (if (fx> dlen0 +lp-max-w+) +lp-max-w+ dlen0)))
    (when (and (fx> dlen 0) (fx> max-b 0))
      (let ((lead (s32vector-ref src src-off))
            (cnt  (atomic-fxbox-ref count-box (memory-order relaxed))))
        (let lp-dup ((i 0))
          (cond
           ((fx< i cnt)
            (let* ((ci (vector-ref cands i))
                   (ct (vector-ref ci 3)))
              (if (fx= (s32vector-ref ct 0) lead)
                (let ((cm (vector-ref ci 0)) (cd (vector-ref ci 1)) (cp (vector-ref ci 2)))
                  (when (or (fx> mlen cm)
                            (and (fx= mlen cm) (fx> from-pool cp))
                            (and (fx= mlen cm) (fx= from-pool cp) (fx> dlen cd)))
                    (vector-set! ci 0 mlen)
                    (vector-set! ci 1 dlen)
                    (vector-set! ci 2 from-pool)
                    (%lp-cand-copy-src! ct src src-off dlen)))
                (lp-dup (fx+ i 1)))))
           ((fx< cnt max-b)
            (let ((ci (vector-ref cands cnt)))
              (vector-set! ci 0 mlen)
              (vector-set! ci 1 dlen)
              (vector-set! ci 2 from-pool)
              (%lp-cand-copy-src! (vector-ref ci 3) src src-off dlen)
              (atomic-fxbox-fetch-add! count-box 1 (memory-order release))))
           (else
            (let lp-w ((i 1) (worst 0))
              (if (fx>= i cnt)
                (let* ((cw (vector-ref cands worst))
                       (wm (vector-ref cw 0)) (wp (vector-ref cw 2)))
                  (when (or (fx> mlen wm) (and (fx= mlen wm) (fx> from-pool wp)))
                    (vector-set! cw 0 mlen)
                    (vector-set! cw 1 dlen)
                    (vector-set! cw 2 from-pool)
                    (%lp-cand-copy-src! (vector-ref cw 3) src src-off dlen)))
                (let* ((ci (vector-ref cands i)) (cw (vector-ref cands worst))
                       (im (vector-ref ci 0)) (ip (vector-ref ci 2))
                       (wm (vector-ref cw 0)) (wp (vector-ref cw 2)))
                  (if (or (fx< im wm) (and (fx= im wm) (fx< ip wp)))
                    (lp-w (fx+ i 1) i)
                    (lp-w (fx+ i 1) worst))))))))))))

(def (%lp-sort-cands! cands (cnt : :fixnum))
  (let lp-i ((i 1))
    (when (fx< i cnt)
      (let* ((key (vector-ref cands i))
             (km  (vector-ref key 0))
             (kp  (vector-ref key 2)))
        (let lp-j ((j i))
          (if (and (fx> j 0)
                   (let* ((prev (vector-ref cands (fx- j 1)))
                          (pm (vector-ref prev 0)) (pp (vector-ref prev 2)))
                     (or (fx> km pm) (and (fx= km pm) (fx> kp pp)))))
            (begin (vector-set! cands j (vector-ref cands (fx- j 1))) (lp-j (fx- j 1)))
            (vector-set! cands j key))))
      (lp-i (fx+ i 1)))))

(def (%lp-make-cands-buf)
  (vector
    (vector 0 0 0 (make-s32vector +lp-max-w+ 0))
    (vector 0 0 0 (make-s32vector +lp-max-w+ 0))
    (vector 0 0 0 (make-s32vector +lp-max-w+ 0))
    (vector 0 0 0 (make-s32vector +lp-max-w+ 0))))

(def (lineage-pool-make-scratch)
  (make-lp-scratch (%lp-make-cands-buf) (make-s32vector +lp-max-w+ 0) (make-atomic-fxbox 0)))

(def (%lp-collect-own-history! (history : :s32vector) (hist-len : :fixnum)
                               (max-w : :fixnum) (min-ngram : :fixnum)
                               (max-b : :fixnum) cands count-box
                               (scan-limit : :fixnum := +lp-own-scans+))
  (when (fx>= hist-len 4)
    (let ((max-n (if (fx> hist-len (fx+ +lp-max-ngram+ 1)) +lp-max-ngram+ (fx- hist-len 2))))
      (when (fx>= max-n min-ngram)
        (let ((last0 (s32vector-ref history (fx- hist-len 2)))
              (last1 (s32vector-ref history (fx- hist-len 1))))
          (let lp ((p (fx- hist-len 4)) (found 0))
            (when (and (fx>= p 0) (or (fx<= scan-limit 0) (fx< found scan-limit)))
              (if (and (fx= (s32vector-ref history p) last0)
                       (fx= (s32vector-ref history (fx+ p 1)) last1))
                (let* ((start (fx+ p 2)) (avail (fx- hist-len start)))
                  (if (fx<= avail 0)
                    (lp (fx- p 1) found)
                    (let ((mlen
                            (let lm ((m 2))
                              (if (and (fx< m max-n)
                                       (fx>= (fx- p (fx- m 1)) 0)
                                       (fx= (s32vector-ref history (fx- p (fx- m 1)))
                                            (s32vector-ref history (fx- hist-len 1 m))))
                                (lm (fx+ m 1))
                                m))))
                      (if (fx< mlen min-ngram)
                        (lp (fx- p 1) found)
                        (let ((take (if (fx< avail max-w) avail max-w)))
                          (%lp-insert-cand! cands count-box max-b mlen take 0 history start)
                          (let ((nf (fx+ found 1)))
                            (unless (and (fx= max-b 1) (fx= mlen max-n) (fx= take max-w))
                              (lp (fx- p 1) nf))))))))
                (lp (fx- p 1) found)))))))))

;; Dual-fenced lock-free SRFI-230 Seqlock single-branch zero-alloc hot path.
;; Returns `0` immediately when closed; returns `#f` ONLY when concurrent write,
;; policy-epoch shift, quarantine, or parent-link requires the 2-level locked path.
(def (%lp-try-propose-ngram-seqlock! pool key (history : :s32vector) (hist-len : :fixnum)
                                     (max-w : :fixnum) (min-n : :fixnum) (max-n : :fixnum)
                                     (out-drafts : :s32vector) (out-off : :fixnum)
                                     out-meta2 out-from-pool)
  (let* ((has-pool? (lineage-pool? pool))
         (closed1   (if has-pool? (lineage-pool-closed? pool) #f)))
    (if closed1
      0
      (let* ((pe1   (if has-pool? (lineage-pool-policy-epoch pool) 0))
             (qcnt1 (if has-pool? (atomic-fxbox-ref (lineage-pool-quarantine-cnt-box pool) (memory-order acquire)) 0))
             (pcnt1 (if has-pool? (atomic-fxbox-ref (lineage-pool-parent-cnt-box pool) (memory-order acquire)) 0))
             (pool-ok?
               (or (not has-pool?)
                   (not (integer? key))
                   (= key 0)
                   (fx< max-n min-n)
                   (and (fx= qcnt1 0) (fx= pcnt1 0)))))
        (if (not pool-ok?)
          #f
          (let* ((use-pool? (and has-pool? (integer? key) (not (= key 0)) (fx>= max-n min-n)))
                 (sl (if use-pool? (%lp-dir-lookup-lockfree pool key) #f))
                 (best-mlen 0) (best-take 0) (best-from 0) (torn? #f))
            (when sl
              (let* ((sbox (lp-slot-seq-box sl))
                     (s1   (atomic-fxbox-ref sbox (memory-order acquire))))
                (if (not (fx= (fxand s1 1) 0))
                  (set! torn? #t)
                  (let ((rc     (lineage-pool-ring-cap pool))
                        (sl-len (lp-slot-len sl)))
                    (when (and (= (lp-slot-key sl) key) (fx>= sl-len 3) (fx<= sl-len rc))
                      (let* ((stoks (lp-slot-tokens sl))
                             (sprev (lp-slot-prev sl))
                             (shead (lp-slot-head sl))
                             (last0 (s32vector-ref history (fx- hist-len 2)))
                             (last1 (s32vector-ref history (fx- hist-len 1)))
                             (h     (%lp-bigram-hash last0 last1))
                             (bpos  -1))
                        (let lp-p ((cur (s32vector-ref shead h)) (probes 0))
                          (when (and (fx>= cur 0) (fx< cur rc) (fx< probes +lp-hash-probes+))
                            (let ((nxt (s32vector-ref sprev cur)) (p cur))
                              (if (or (fx>= (fx+ p 2) sl-len)
                                      (not (fx= (s32vector-ref stoks p) last0))
                                      (not (fx= (s32vector-ref stoks (fx+ p 1)) last1))
                                      (fx= (s32vector-ref stoks (fx+ p 2)) +lp-sep+))
                                (lp-p nxt (fx+ probes 1))
                                (let ((mlen
                                        (let lm ((m 2))
                                          (if (and (fx< m max-n) (fx>= p (fx- m 1)))
                                            (let ((tk (s32vector-ref stoks (fx- p (fx- m 1)))))
                                              (if (or (fx= tk +lp-sep+)
                                                      (not (fx= tk (s32vector-ref history (fx- hist-len 1 m)))))
                                                m
                                                (lm (fx+ m 1))))
                                            m))))
                                  (if (fx< mlen min-n)
                                    (lp-p nxt (fx+ probes 1))
                                    (let* ((start (fx+ p 2))
                                           (take
                                             (let lt ((k 0))
                                               (if (and (fx< k max-w) (fx< (fx+ start k) sl-len))
                                                 (if (fx= (s32vector-ref stoks (fx+ start k)) +lp-sep+)
                                                   k (lt (fx+ k 1)))
                                                 k))))
                                      (when (and (fx> take 0)
                                                 (or (fx> mlen best-mlen)
                                                     (and (fx= mlen best-mlen) (fx= best-take 0))
                                                     (and (fx= mlen best-mlen)
                                                          (fx= (s32vector-ref stoks start)
                                                               (s32vector-ref stoks (fx+ bpos 2)))
                                                          (fx> take best-take))))
                                        (set! best-mlen mlen) (set! best-take take)
                                        (set! best-from 1)    (set! bpos p))
                                      (unless (and (fx= best-mlen max-n) (fx= best-take max-w))
                                        (lp-p nxt (fx+ probes 1))))))))))
                        (when (fx> best-take 0)
                          (let ((start (fx+ bpos 2)))
                            (let lpc ((k 0))
                              (when (fx< k best-take)
                                (s32vector-set! out-drafts (fx+ out-off k) (s32vector-ref stoks (fx+ start k)))
                                (lpc (fx+ k 1))))))))
                    ;; Dual-fence validation across slot seq, policy epoch, quarantine, parent, and close.
                    (atomic-fence (memory-order acquire))
                    (let ((s2      (atomic-fxbox-ref sbox (memory-order acquire)))
                          (pe2     (lineage-pool-policy-epoch pool))
                          (qcnt2   (atomic-fxbox-ref (lineage-pool-quarantine-cnt-box pool) (memory-order acquire)))
                          (pcnt2   (atomic-fxbox-ref (lineage-pool-parent-cnt-box pool) (memory-order acquire)))
                          (closed2 (lineage-pool-closed? pool)))
                      (when (or closed2
                                (not (fx= s1 s2))
                                (not (fx= pe1 pe2))
                                (not (fx= qcnt2 0))
                                (not (fx= pcnt2 0))
                                (and (fx> best-take 0) (not (= (lp-slot-key sl) key))))
                        (set! torn? #t)))))))
            (if torn?
              #f
              (begin
                (when (fx>= hist-len 4)
                  (let ((own-max-n (if (fx> hist-len (fx+ +lp-max-ngram+ 1)) +lp-max-ngram+ (fx- hist-len 2)))
                        (scan-lim  (if has-pool? +lp-own-scans+ 0)))
                    (when (and (fx>= own-max-n min-n) (fx> own-max-n best-mlen))
                      (let ((last0 (s32vector-ref history (fx- hist-len 2)))
                            (last1 (s32vector-ref history (fx- hist-len 1)))
                            (own-pos -1))
                        (let lp ((p (fx- hist-len 4)) (found 0))
                          (when (and (fx>= p 0) (or (fx<= scan-lim 0) (fx< found scan-lim)))
                            (if (and (fx= (s32vector-ref history p) last0)
                                     (fx= (s32vector-ref history (fx+ p 1)) last1))
                              (let* ((start (fx+ p 2)) (avail (fx- hist-len start)))
                                (if (fx<= avail 0)
                                  (lp (fx- p 1) found)
                                  (let ((mlen
                                          (let lm ((m 2))
                                            (if (and (fx< m own-max-n)
                                                     (fx>= (fx- p (fx- m 1)) 0)
                                                     (fx= (s32vector-ref history (fx- p (fx- m 1)))
                                                          (s32vector-ref history (fx- hist-len 1 m))))
                                              (lm (fx+ m 1)) m))))
                                    (if (fx< mlen min-n)
                                      (lp (fx- p 1) found)
                                      (let ((take (if (fx< avail max-w) avail max-w)))
                                        (when (or (fx> mlen best-mlen)
                                                  (and (fx= best-from 0) (fx= mlen best-mlen)
                                                       (fx>= own-pos 0)
                                                       (fx= (s32vector-ref history start)
                                                            (s32vector-ref history (fx+ own-pos 2)))
                                                       (fx> take best-take)))
                                          (set! best-mlen mlen) (set! best-take take)
                                          (set! best-from 0)    (set! own-pos p))
                                        (let ((nf (fx+ found 1)))
                                          (unless (and (fx= best-mlen own-max-n) (fx= best-take max-w))
                                            (lp (fx- p 1) nf))))))))
                              (lp (fx- p 1) found))))
                        (when (fx>= own-pos 0)
                          (let ((start (fx+ own-pos 2)))
                            (let lpo ((k 0))
                              (when (fx< k best-take)
                                (s32vector-set! out-drafts (fx+ out-off k) (s32vector-ref history (fx+ start k)))
                                (lpo (fx+ k 1))))))))))
                (when (fx> best-take 0)
                  (when (and (s32vector? out-meta2) (fx>= (s32vector-length out-meta2) 2))
                    (s32vector-set! out-meta2 0 best-mlen) (s32vector-set! out-meta2 1 best-from))
                  (when (and (u32vector? out-meta2) (fx>= (u32vector-length out-meta2) 2))
                    (u32vector-set! out-meta2 0 best-mlen) (u32vector-set! out-meta2 1 best-from))
                  (when (and (s32vector? out-from-pool) (fx>= (s32vector-length out-from-pool) 1))
                    (s32vector-set! out-from-pool 0 best-from))
                  (when (and (fx> best-from 0) has-pool?)
                    (%lp-record-hit! pool key)))
                best-take))))))))

(def (%lp-propose-tree-core! pool key (history : :s32vector) (hist-len : :fixnum)
                             (max-w0 : :fixnum) (min-ngram0 : :fixnum) (max-b0 : :fixnum)
                             (out-branch-tokens : :s32vector) (out-off : :fixnum) out-branch-lens
                             out-meta2 out-from-pool (scratch #f)) => :fixnum
  (when (and (s32vector? out-meta2) (fx>= (s32vector-length out-meta2) 2))
    (s32vector-set! out-meta2 0 0) (s32vector-set! out-meta2 1 0))
  (when (and (u32vector? out-meta2) (fx>= (u32vector-length out-meta2) 2))
    (u32vector-set! out-meta2 0 0) (u32vector-set! out-meta2 1 0))
  (when (and (s32vector? out-from-pool) (fx>= (s32vector-length out-from-pool) 1))
    (s32vector-set! out-from-pool 0 0))
  (if (or (and (lineage-pool? pool) (lineage-pool-closed? pool))
          (fx<= max-w0 0) (fx<= max-b0 0) (fx< hist-len 2) (fx< out-off 0)
          (fx> hist-len (s32vector-length history)))
    0
    (let* ((max-b (if (fx> max-b0 4) 4 max-b0))
           (max-w (if (fx> max-w0 +lp-max-w+) +lp-max-w+ max-w0))
           (min-n (if (fx< min-ngram0 2) 2 min-ngram0))
           (max-n (if (fx>= hist-len +lp-max-ngram+) +lp-max-ngram+ hist-len))
           (cands (if (lp-scratch? scratch) (lp-scratch-cands scratch) (%lp-make-cands-buf)))
           (tmp   (if (lp-scratch? scratch) (lp-scratch-tmp scratch) (make-s32vector +lp-max-w+ 0)))
           (count-box (if (lp-scratch? scratch)
                        (let ((cb (lp-scratch-count-box scratch)))
                          (atomic-fxbox-set! cb 0 (memory-order release))
                          cb)
                        (make-atomic-fxbox 0)))
           (quarantined? #f))
      (when (and (lineage-pool? pool) (integer? key) (not (= key 0)) (fx>= max-n min-n))
        (let* ((rc    (lineage-pool-ring-cap pool))
               (last0 (s32vector-ref history (fx- hist-len 2)))
               (last1 (s32vector-ref history (fx- hist-len 1)))
               (h     (%lp-bigram-hash last0 last1))
               (probe-pairs
                 (with-completion-fifo-gate (lineage-pool-mu pool)
                   (cond
                    ((lineage-pool-closed? pool)
                     (set! quarantined? #t)
                     '())
                    ((%lp-chain-quarantined-locked? pool key)
                     (set! quarantined? #t)
                     '())
                    (else
                     (let ((ktbl (lineage-pool-key-tbl pool)))
                       (let lp-k ((ks (cons key (%lp-ancestors-full-locked pool key))) (acc '()))
                         (if (null? ks)
                           (reverse acc)
                           (let* ((pk (car ks)) (sl (hash-get ktbl pk)))
                             (lp-k (cdr ks) (if sl (cons (cons pk sl) acc) acc)))))))))))
          (for-each
            (lambda (pair)
              (let ((pk (car pair)) (sl (cdr pair)))
                (with-completion-fifo-gate (lp-slot-mu sl)
                  (when (and (not (lineage-pool-closed? pool))
                             (= (lp-slot-key sl) pk)
                             (fx>= (lp-slot-len sl) 3))
                    (let ((sl-len (lp-slot-len sl)) (stoks (lp-slot-tokens sl))
                          (sprev  (lp-slot-prev sl)) (shead (lp-slot-head sl)))
                      (let lp-p ((cur (s32vector-ref shead h)) (probes 0))
                        (when (and (fx>= cur 0) (fx< cur rc) (fx< probes +lp-hash-probes+))
                          (let ((nxt (s32vector-ref sprev cur)) (p cur))
                            (if (or (fx>= (fx+ p 2) sl-len)
                                    (not (fx= (s32vector-ref stoks p) last0))
                                    (not (fx= (s32vector-ref stoks (fx+ p 1)) last1))
                                    (fx= (s32vector-ref stoks (fx+ p 2)) +lp-sep+))
                              (lp-p nxt (fx+ probes 1))
                              (let ((mlen
                                      (let lm ((m 2))
                                        (if (and (fx< m max-n) (fx>= p (fx- m 1)))
                                          (let ((tk (s32vector-ref stoks (fx- p (fx- m 1)))))
                                            (if (or (fx= tk +lp-sep+)
                                                    (not (fx= tk (s32vector-ref history (fx- hist-len 1 m)))))
                                              m (lm (fx+ m 1))))
                                          m))))
                                (if (fx< mlen min-n)
                                  (lp-p nxt (fx+ probes 1))
                                  (let* ((start (fx+ p 2))
                                         (take
                                           (let lt ((k 0))
                                             (if (and (fx< k max-w) (fx< (fx+ start k) sl-len))
                                               (let ((tk (s32vector-ref stoks (fx+ start k))))
                                                 (if (fx= tk +lp-sep+)
                                                   k (begin (s32vector-set! tmp k tk) (lt (fx+ k 1)))))
                                               k))))
                                    (when (fx> take 0)
                                      (%lp-insert-cand! cands count-box max-b mlen take 1 tmp 0))
                                    (unless (and (fx= max-b 1) (fx= mlen max-n) (fx= take max-w))
                                      (lp-p nxt (fx+ probes 1)))))))))))))))
            probe-pairs)))
      (unless quarantined?
        (%lp-collect-own-history! history hist-len max-w min-n max-b cands count-box
                                  (if (lineage-pool? pool) +lp-own-scans+ 0)))
      (let ((cnt (atomic-fxbox-ref count-box (memory-order relaxed))))
        (if (fx= cnt 0)
          0
          (begin
            (%lp-sort-cands! cands cnt)
            (let* ((top (vector-ref cands 0))
                   (top-mlen (vector-ref top 0))
                   (top-from (vector-ref top 2)))
              (let lp-o ((i 0))
                (when (fx< i cnt)
                  (let* ((ci (vector-ref cands i)) (dl (vector-ref ci 1))
                         (ct (vector-ref ci 3)) (base (fx+ out-off (fx* i max-w))))
                    (when (u32vector? out-branch-lens) (u32vector-set! out-branch-lens i dl))
                    (let lp-k ((k 0))
                      (when (fx< k dl)
                        (s32vector-set! out-branch-tokens (fx+ base k) (s32vector-ref ct k))
                        (lp-k (fx+ k 1)))))
                  (lp-o (fx+ i 1))))
              (when (and (s32vector? out-meta2) (fx>= (s32vector-length out-meta2) 2))
                (s32vector-set! out-meta2 0 top-mlen) (s32vector-set! out-meta2 1 top-from))
              (when (and (u32vector? out-meta2) (fx>= (u32vector-length out-meta2) 2))
                (u32vector-set! out-meta2 0 top-mlen) (u32vector-set! out-meta2 1 top-from))
              (when (and (s32vector? out-from-pool) (fx>= (s32vector-length out-from-pool) 1))
                (s32vector-set! out-from-pool 0 top-from))
              (when (and (fx> top-from 0) (lineage-pool? pool))
                (%lp-record-hit! pool key))
              cnt)))))))

(def (%lp-propose-single! pool key (history : :s32vector) (hist-len : :fixnum)
                          (max-w0 : :fixnum) (min-ngram0 : :fixnum)
                          (out-drafts : :s32vector) (out-off : :fixnum)
                          out-meta2 out-from-pool) => :fixnum
  (when (and (s32vector? out-meta2) (fx>= (s32vector-length out-meta2) 2))
    (s32vector-set! out-meta2 0 0) (s32vector-set! out-meta2 1 0))
  (when (and (u32vector? out-meta2) (fx>= (u32vector-length out-meta2) 2))
    (u32vector-set! out-meta2 0 0) (u32vector-set! out-meta2 1 0))
  (when (and (s32vector? out-from-pool) (fx>= (s32vector-length out-from-pool) 1))
    (s32vector-set! out-from-pool 0 0))
  (if (or (and (lineage-pool? pool) (lineage-pool-closed? pool))
          (fx<= max-w0 0) (fx< hist-len 2) (fx< out-off 0)
          (fx> hist-len (s32vector-length history)))
    0
    (let* ((max-w (if (fx> max-w0 +lp-max-w+) +lp-max-w+ max-w0))
           (min-n (if (fx< min-ngram0 2) 2 min-ngram0))
           (max-n (if (fx>= hist-len +lp-max-ngram+) +lp-max-ngram+ hist-len))
           (fast  (%lp-try-propose-ngram-seqlock! pool key history hist-len max-w min-n max-n
                                                  out-drafts out-off out-meta2 out-from-pool)))
      (if (fixnum? fast)
        fast
        (let* ((blens (make-u32vector 1 0))
               (nb (%lp-propose-tree-core! pool key history hist-len max-w0 min-ngram0 1
                                           out-drafts out-off blens out-meta2 out-from-pool #f)))
          (if (fx> nb 0) (u32vector-ref blens 0) 0))))))

(def (lineage-pool-propose-tree! pool key (history : :s32vector) (hist-len : :fixnum)
                                 (max-w : :fixnum) (min-ngram : :fixnum) (max-branches : :fixnum)
                                 (out-branch-tokens : :s32vector) (out-branch-lens : :u32vector)
                                 (out-from-pool #f)) => :fixnum
  (%lp-propose-tree-core! pool key history hist-len max-w min-ngram max-branches
                          out-branch-tokens 0 out-branch-lens #f out-from-pool #f))

(def (lineage-pool-propose-tree-scratch! pool key (history : :s32vector) (hist-len : :fixnum)
                                         (max-w : :fixnum) (min-ngram : :fixnum) (max-branches : :fixnum)
                                         (out-branch-tokens : :s32vector) (out-branch-lens : :u32vector)
                                         scratch (out-from-pool #f)) => :fixnum
  (%lp-propose-tree-core! pool key history hist-len max-w min-ngram max-branches
                          out-branch-tokens 0 out-branch-lens #f out-from-pool scratch))

(def (lineage-pool-propose-ex! pool key (history : :s32vector) (hist-len : :fixnum)
                               (max-w : :fixnum) (min-ngram : :fixnum)
                               (out-drafts : :s32vector) (out-off : :fixnum) out-meta2) => :fixnum
  (%lp-propose-single! pool key history hist-len max-w min-ngram out-drafts out-off out-meta2 #f))

(def (lineage-pool-propose-ngram! pool key (history : :s32vector) (hist-len : :fixnum)
                                  (max-w : :fixnum) (min-ngram : :fixnum)
                                  (out-drafts : :s32vector) (out-from-pool #f)) => :fixnum
  (%lp-propose-single! pool key history hist-len max-w min-ngram out-drafts 0 #f out-from-pool))

(def (lineage-pool-propose-vsync! pool key (history : :s32vector) (hist-len : :fixnum)
                                  (req-w : :fixnum) (min-ngram : :fixnum)
                                  (per-tok-us : :fixnum) (forced-singleton? : :boolean)
                                  (out-drafts : :s32vector))
  (cond
   (forced-singleton? (values 'tier0-forced-zero-dram 0))
   ((and (lineage-pool? pool) (lineage-pool-closed? pool)) (values 'closed-pool 0))
   ((and (lineage-pool? pool) (lineage-pool-quarantined? pool key)) (values 'quarantined-dead-cone 0))
   (else
    (let* ((eff-w (fxmin (fxmin req-w +lp-max-w+)
                         (vsync-tree-width-clamp req-w (fxmax 1 per-tok-us))))
           (n (%lp-propose-single! pool key history hist-len eff-w min-ngram out-drafts 0 #f #f)))
      (values (if (fx> n 0) 'tier1-lineage-draft 'tier1-miss) n)))))

(def (spec-propose-ngram! (history : :s32vector) (hist-len : :fixnum)
                          (max-w : :fixnum) (min-ngram : :fixnum)
                          (out-drafts : :s32vector)) => :fixnum
  (%lp-propose-single! #f 0 history hist-len max-w min-ngram out-drafts 0 #f #f))

(def (spec-propose-tree! (history : :s32vector) (hist-len : :fixnum)
                         (max-w : :fixnum) (min-ngram : :fixnum) (max-branches : :fixnum)
                         (out-branch-tokens : :s32vector) (out-branch-lens : :u32vector)) => :fixnum
  (%lp-propose-tree-core! #f 0 history hist-len max-w min-ngram max-branches
                          out-branch-tokens 0 out-branch-lens #f #f #f))

(def %lp-create         lineage-pool-create)
(def %lp-closed?        lineage-pool-closed?)
(def %lp-close!         lineage-pool-close!)
(def %lp-policy-epoch   lineage-pool-policy-epoch)
(def %lp-make-scratch   lineage-pool-make-scratch)
(def %lp-clear-all!     lineage-pool-clear-all!)
(def %lp-evict!         lineage-pool-evict!)
(def %lp-append!        lineage-pool-append!)
(def %lp-propose-ex!    lineage-pool-propose-ex!)
(def %lp-propose-ng!    lineage-pool-propose-ngram!)
(def %lp-propose-tr!    lineage-pool-propose-tree!)
(def %lp-propose-trs!   lineage-pool-propose-tree-scratch!)
(def %lp-propose-vsync! lineage-pool-propose-vsync!)
(def %lp-spec-ng!       spec-propose-ngram!)
(def %lp-spec-tr!       spec-propose-tree!)
(def %lp-hits           lineage-pool-hits)
(def %lp-appends        lineage-pool-appends)
(def %lp-active         lineage-pool-active-lineages)
(def %lp-link-parent!   lineage-pool-link-parent!)
(def %lp-quarantine!    lineage-pool-quarantine!)
(def %lp-quarantined?   lineage-pool-quarantined?)
(def %lp-ancestors      lineage-pool-ancestors)
(def %lp-ascent-facts   lineage-pool-ascent-facts)
(def %lp-make-session   lineage-session-create)
(def %lp-sess-close!    lineage-session-close!)
(def %lp-sess-clear!    lineage-session-clear-all!)
(def %lp-sess-metrics   lineage-session-metrics)
(def %lp-salt-key       salt-lineage-key-with-producer)

(.def (LineagePoolDrafter. self [AlgorithmEngineBase.])
  feature-name: 'lineage-pool
  implementation-name: 'zero-ffi-seqlock-ascent-lineage-pool-drafter
  zero-ulp-exact?: #t
  zero-ffi?: #t
  create:                (lambda (max-lineages ring-cap) (%lp-create max-lineages ring-cap))
  closed?:               (lambda (pool) (%lp-closed? pool))
  close!:                (lambda (pool) (%lp-close! pool))
  policy-epoch:          (lambda (pool) (%lp-policy-epoch pool))
  make-scratch:          (lambda () (%lp-make-scratch))
  clear-all!:            (lambda (pool) (%lp-clear-all! pool))
  evict!:                (lambda (pool key) (%lp-evict! pool key))
  append!:               (lambda (pool key toks n sep) (%lp-append! pool key toks n sep))
  propose-ex!:           (lambda (pool key hist hlen mw mn out off meta2)
                           (%lp-propose-ex! pool key hist hlen mw mn out off meta2))
  propose-ngram!:        (lambda (pool key hist hlen mw mn out . opt)
                           (%lp-propose-ng! pool key hist hlen mw mn out (if (pair? opt) (car opt) #f)))
  propose-tree!:         (lambda (pool key hist hlen mw mn mb ot ol . opt)
                           (%lp-propose-tr! pool key hist hlen mw mn mb ot ol (if (pair? opt) (car opt) #f)))
  propose-tree-scratch!: (lambda (pool key hist hlen mw mn mb ot ol sc . opt)
                           (%lp-propose-trs! pool key hist hlen mw mn mb ot ol sc (if (pair? opt) (car opt) #f)))
  propose-vsync!:        (lambda (pool key hist hlen rw mn pt-us forced? out)
                           (%lp-propose-vsync! pool key hist hlen rw mn pt-us forced? out))
  spec-propose-ngram!:   (lambda (hist hlen mw mn out) (%lp-spec-ng! hist hlen mw mn out))
  spec-propose-tree!:    (lambda (hist hlen mw mn mb ot ol) (%lp-spec-tr! hist hlen mw mn mb ot ol))
  hits:                  (lambda (pool) (%lp-hits pool))
  appends:               (lambda (pool) (%lp-appends pool))
  active-lineages:       (lambda (pool) (%lp-active pool))
  link-parent!:          (lambda (pool child parent) (%lp-link-parent! pool child parent))
  quarantine!:           (lambda (pool key) (%lp-quarantine! pool key))
  quarantined?:          (lambda (pool key) (%lp-quarantined? pool key))
  ancestors:             (lambda (pool key) (%lp-ancestors pool key))
  ascent-facts:          (lambda (pool) (%lp-ascent-facts pool))
  make-session-ledger:   (lambda (ml rc stride) (%lp-make-session ml rc stride))
  session-close!:        (lambda (ledger) (%lp-sess-close! ledger))
  session-clear-all!:    (lambda (ledger) (%lp-sess-clear! ledger))
  session-metrics:       (lambda (ledger) (%lp-sess-metrics ledger))
  salt-key:              (lambda (base prod) (%lp-salt-key base prod)))

(def (%lp-ctx-get ctx key default)
  (let ((p (and (list? ctx) (assq key ctx))))
    (if p (cdr p) default)))

(defmethod/tracked (engine-contract-admissible? (eng (prototype LineagePoolDrafter.)) ctx)
  (qualifier contract-and)
  (let ((ml    (%lp-ctx-get ctx 'max-lineages 32))
        (rc    (%lp-ctx-get ctx 'ring-cap 4096))
        (open? (%lp-ctx-get ctx 'pool-open? #t))
        (dual? (%lp-ctx-get ctx 'seqlock-dual-fenced? #t)))
    (and (fixnum? ml) (fx> ml 0)
         (fixnum? rc) (fx>= rc 32)
         (boolean? open?) open?
         (boolean? dual?) dual?)))

(defmethod/tracked (engine-capabilities (eng (prototype LineagePoolDrafter.)))
  (qualifier policy-append)
  '(dual-fenced-seqlock-trajectory-drafting
    full-graph-acyclic-lineage-quarantine
    unwind-safe-seqlock-even-parity
    exact-once-atomic-close-fence
    serialized-trajectory-session-ledger
    monotonic-bigram-seam-streaming
    zero-ffi-producer-salted-isolation))

(defmethod/tracked (engine-specialize (eng (prototype LineagePoolDrafter.))
                                      (regime (prototype ColdNoveltyServingRegime.)))
  '((strategy . conservative-high-precision-ngram-drafting)
    (min-ngram . 3)
    (max-draft-width . 4)
    (max-branches . 1)
    (stream-stride . 4)
    (dual-policy-fence? . #t)))

(defmethod/tracked (engine-specialize (eng (prototype LineagePoolDrafter.))
                                      (regime (prototype RecurrentBarrierServingRegime.)))
  '((strategy . aggressive-multi-branch-trajectory-reuse)
    (min-ngram . 2)
    (max-draft-width . 16)
    (max-branches . 4)
    (stream-stride . 2)
    (dual-policy-fence? . #t)))
