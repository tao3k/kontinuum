;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Bounded Org-Section EMUU-KV Slab Pool, LRU Eviction, DReD Partial
;;; Invalidation, & Pool Telemetry
;;; (`runtime/residency/features/idwr-span-stream/structural-kv-trigger-pool.ss`).
;;;
;;; Re-exported transparently by `structural-kv-trigger.ss`.
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :std/list/list filter)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-effective-avail-mib
                 host-memory-telemetry-kernel-pressure-level)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core
                 c4-fnv1a-64-string)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/epistemic-arena
                 emmu-direct-arena?
                 emmu-arena-create-direct
                 emmu-arena-free-direct!
                 emmu-publish-direct!
                 emmu-dred-invalidate-direct!)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/kv-hit-lattice/structural-kv-policy
                 +structural-kv-max-gpu-slab-bytes+
                 +structural-kv-max-host-anchor-bytes+
                 structural-kv-adaptive-host-anchor-cap-bytes
                 structural-kv-admit-section-hit?)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-contract
                 ics-org-element-section-spec-id
                 ics-org-element-section-spec-raw-content-digest
                 ics-compute-org-dred-blast-radius)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/pyramidal-index/silicon-index
                 ics-emmu-kv-slab-freed?
                 ics-emmu-kv-slab?
                 ics-emmu-kv-slab-total-bytes
                 ics-capture-emmu-kv-slab!
                 ics-free-emmu-kv-slab!)
        (only-in "../../epistemic-emmu-kv-slab-codec.ss"
                 ics-free-physical-emmu-kv-bundle!))

(export
  %now-ms
  %list->s32
  %lcp-len
  %take-k
  %drop-k
  %evict-lru-anchor-emkv2!
  %lookup-section-slab
  %store-section-slab!
  (struct-out structural-section-slab-entry)
  (struct-out structural-anchor-emkv2-entry)
  (struct-out structural-kv-pool)
  create-structural-kv-pool
  structural-kv-pool-clear!
  structural-kv-pool-close!
  structural-kv-pool-dred-invalidate!
  structural-kv-pool-record-hit-mode!
  structural-kv-pool-stats)

(def (%now-ms) => :flonum
  (fl* (host-clock-now-s) 1000.0))

(def (%put-u64-le! (dst : :u8vector) (off : :fixnum) (val : :integer)) => :void
  (do ((k 0 (fx+ k 1))) ((fx>= k 8))
    (u8vector-set! dst (fx+ off k) (bitwise-and (arithmetic-shift val (fx* -8 k)) #xFF)))
  (void))

(def (%make-spine32 (anc : :string) (dig : :string)) => :u8vector
  (let ((out (make-u8vector 32 0)))
    (%put-u64-le! out 0  (c4-fnv1a-64-string (string-append "sk0|" anc "|" dig)))
    (%put-u64-le! out 8  (c4-fnv1a-64-string (string-append "sk1|" dig "|" anc)))
    (%put-u64-le! out 16 (c4-fnv1a-64-string (string-append "sk2|" anc)))
    (%put-u64-le! out 24 (c4-fnv1a-64-string (string-append "sk3|" dig)))
    out))

(def (%make-ghost16 (dig : :string)) => :u8vector
  (let ((out (make-u8vector 16 0)))
    (%put-u64-le! out 0 (c4-fnv1a-64-string (string-append "sg0|" dig)))
    (%put-u64-le! out 8 (c4-fnv1a-64-string (string-append "sg1|" dig)))
    out))

(def (%list->s32 (xs : :list)) => :s32vector
  (let* ((n (length xs)) (v (make-s32vector n 0)))
    (let lp ((cur xs) (i 0))
      (when (fx< i n)
        (s32vector-set! v i (:- (car cur) :fixnum))
        (lp (cdr cur) (fx+ i 1))))
    v))

(def (%lcp-len (a : :list) (b : :list) (lim : :fixnum)) => :fixnum
  (let lp ((xs a) (ys b) (k 0 :- :fixnum)) => :fixnum
    (if (or (fx>= k lim) (null? xs) (null? ys))
      k
      (if (fx= (:- (car xs) :fixnum) (:- (car ys) :fixnum))
        (lp (cdr xs) (cdr ys) (fx+ k 1))
        k))))

(def (%take-k (xs : :list) (k : :fixnum)) => :list
  (let lp ((cur xs) (rem k) (acc '()))
    (if (or (fx<= rem 0) (null? cur))
      (reverse acc)
      (lp (cdr cur) (fx- rem 1) (cons (car cur) acc)))))

(def (%drop-k (xs : :list) (k : :fixnum)) => :list
  (let lp ((cur xs) (rem k))
    (if (or (fx<= rem 0) (null? cur)) cur (lp (cdr cur) (fx- rem 1)))))

;; ============================================================================
;; 1. Bounded Org-Section EMUU-KV Slab Pool + Host-RAM `"EMKV2"` Anchor Pool
;; ============================================================================

(defstruct structural-section-slab-entry
  ((arena-slot-id      : :fixnum)
   (tenant-tag         : :fixnum)
   (anchor-digest      : :string)
   (section-id         : :string)
   (content-digest     : :string)
   (raw-content-digest : :string)
   (is-anchor?         : :boolean)
   (token-ids          : :list)
   (token-len          : :fixnum)
   (slab               : :t)       ;; `ics-emmu-kv-slab`
   (byte-size          : :integer)
   (dred-invalidated?  : :boolean)
   (last-use-seq       : :fixnum))
  transparent: #t
  final: #t)

(defstruct structural-anchor-emkv2-entry
  ((tenant-tag    : :fixnum)
   (anchor-digest : :string)
   (toks          : :list)
   (tok-len       : :fixnum)
   (raw-u8        : :u8vector)
   (byte-size     : :integer)
   (last-use-seq  : :fixnum)
   (doc-key       : :string))
  transparent: #t
  final: #t)

(defstruct structural-kv-pool
  ((arena              : :t)       ;; `emmu-direct-arena` Plane-A seqlock
   (arena-cap          : :fixnum)
   (next-arena-slot    : :fixnum)
   (seq                : :fixnum)
   (section-slabs      : :list)    ;; list of `structural-section-slab-entry`
   (gpu-slab-bytes     : :integer)
   (max-gpu-slab-bytes : :integer)
   (anchor-emkv2s      : :list)    ;; list of `structural-anchor-emkv2-entry` (Host-RAM, 0 B GPU)
   (host-anchor-bytes  : :integer)
   (max-host-bytes     : :integer)
   (last-hit-mode      : :symbol)
   (last-blit-ms       : :flonum)
   (last-dred-inv      : :fixnum)
   ;; Lock-free telemetry counters
   mode0-hits-b
   mode1a-hits-b
   mode2-hits-b
   mode3-hits-b
   emkv2-anchor-hits-b
   dred-invalidations-b
   structural-saved-toks-b
   cross-tenant-rejects-b
   gdn-reorder-rejects-b
   faults-b)
  final: #t)

(def (create-structural-kv-pool
       (max-gpu-bytes : :integer := +structural-kv-max-gpu-slab-bytes+)
       (max-host-bytes : :integer := +structural-kv-max-host-anchor-bytes+))
  => structural-kv-pool
  (let* ((cap   256)
         (arena (with-catch (lambda (_) #f) (lambda () (emmu-arena-create-direct cap)))))
    (make-structural-kv-pool
      arena cap 0 0 '() 0 (max 0 max-gpu-bytes)
      '() 0 (max 0 max-host-bytes)
      'cold-prefill 0.0 0
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
      (make-atomic-fxbox 0))))

(def (%free-section-entry-gpu! prog (e : structural-section-slab-entry)) => :void
  (let ((sb (structural-section-slab-entry-slab e)))
    (when (and prog (ics-emmu-kv-slab? sb))
      (with-catch (lambda (_) (void)) (lambda () (ics-free-emmu-kv-slab! prog sb)))))
  (void))

(def (structural-kv-pool-clear! pool prog) => :void
  (when (structural-kv-pool? pool)
    (using (p pool :- structural-kv-pool)
      (let ((had-host? (> p.host-anchor-bytes 0)))
        (for-each (lambda (e) (%free-section-entry-gpu! prog e)) p.section-slabs)
        (set! p.section-slabs '())
        (set! p.gpu-slab-bytes 0)
        (set! p.anchor-emkv2s '())
        (set! p.host-anchor-bytes 0)
        (when had-host? (##gc)))))
  (void))

(def (structural-kv-pool-close! pool prog) => :void
  (when (structural-kv-pool? pool)
    (structural-kv-pool-clear! pool prog)
    (using (p pool :- structural-kv-pool)
      (when (emmu-direct-arena? p.arena)
        (with-catch (lambda (_) (void)) (lambda () (emmu-arena-free-direct! p.arena)))
        (set! p.arena #f))))
  (void))

(def (%evict-lru-section-slab! (p : structural-kv-pool) prog (pinned : :list := '())) => :boolean
  (let* ((slabs (structural-kv-pool-section-slabs p))
         (cands (if (null? pinned) slabs (filter (lambda (x) (not (memq x pinned))) slabs))))
    (if (null? cands) #f
      (let* ((victim (let lp ((r (cdr cands)) (best (car cands)))
                       (if (null? r) best
                         (lp (cdr r) (if (fx< (structural-section-slab-entry-last-use-seq (car r))
                                              (structural-section-slab-entry-last-use-seq best))
                                       (car r) best)))))
             (vbytes (structural-section-slab-entry-byte-size victim)))
        (%free-section-entry-gpu! prog victim)
        (set! (structural-kv-pool-section-slabs p) (filter (lambda (x) (not (eq? x victim))) slabs))
        (set! (structural-kv-pool-gpu-slab-bytes p) (max 0 (- (structural-kv-pool-gpu-slab-bytes p) vbytes)))
        #t))))

(def (%anchor-evict-tier (e : structural-anchor-emkv2-entry) (pt : :fixnum) (pdk : :string) (ps : :fixnum)) => :fixnum
  (let ((edk (structural-anchor-emkv2-entry-doc-key e)))
    (cond ((and (fx> (string-length pdk) 0) (fx= (structural-anchor-emkv2-entry-tenant-tag e) pt)
                (string=? edk pdk) (fx< (structural-anchor-emkv2-entry-tok-len e) ps)) 0)
          ((fx> (string-length edk) 0) 1)
          (else 2))))

(def (%evict-lru-anchor-emkv2! (p : structural-kv-pool) (pt : :fixnum := -1) (pdk : :string := "") (ps : :fixnum := 0)) => :boolean
  (let ((ancs (structural-kv-pool-anchor-emkv2s p)))
    (if (null? ancs) #f
      (let* ((victim (let lp ((r (cdr ancs)) (best (car ancs)))
                       (if (null? r) best
                         (let* ((c (car r)) (tc (%anchor-evict-tier c pt pdk ps)) (tb (%anchor-evict-tier best pt pdk ps)))
                           (lp (cdr r) (if (or (fx< tc tb)
                                               (and (fx= tc tb)
                                                    (fx< (structural-anchor-emkv2-entry-last-use-seq c)
                                                         (structural-anchor-emkv2-entry-last-use-seq best))))
                                         c best))))))
             (vbytes (structural-anchor-emkv2-entry-byte-size victim)))
        (set! (structural-kv-pool-anchor-emkv2s p) (filter (lambda (x) (not (eq? x victim))) ancs))
        (set! (structural-kv-pool-host-anchor-bytes p) (max 0 (- (structural-kv-pool-host-anchor-bytes p) vbytes)))
        (when (>= vbytes (* 32 1024 1024)) (##gc))
        #t))))

;; Mode 3 DReD `O(blast_radius)` Invalidation (Lean Theorem 5):
;; Marks and frees ONLY cached section slabs whose `section-id` lies in the
;; transitive `:AFTER:` / `:DEPENDS_ON:` blast radius of any edited section,
;; preserving 100% of unaffected orthogonal sibling slabs!
(def (structural-kv-pool-dred-invalidate!
       (pool : structural-kv-pool) prog
       (tenant-tag : :fixnum)
       (anchor-dig : :string)
       (incoming-sections : :list)
       (after-edges : :list)) => :fixnum
  (using (p pool :- structural-kv-pool)
    (let ((edited-ids '()))
      (for-each
        (lambda (sec)
          (let* ((sid  (ics-org-element-section-spec-id sec))
                 (rdig (ics-org-element-section-spec-raw-content-digest sec)))
            (let lp ((xs p.section-slabs))
              (when (pair? xs)
                (let ((e (:- (car xs) structural-section-slab-entry)))
                  (if (and (not (structural-section-slab-entry-dred-invalidated? e))
                           (fx= (structural-section-slab-entry-tenant-tag e) tenant-tag)
                           (string=? (structural-section-slab-entry-anchor-digest e) anchor-dig)
                           (string=? (structural-section-slab-entry-section-id e) sid)
                           (not (string=? (structural-section-slab-entry-raw-content-digest e) rdig)))
                    (unless (member sid edited-ids) (set! edited-ids (cons sid edited-ids)))
                    (lp (cdr xs))))))))
        incoming-sections)
      (if (null? edited-ids)
        0
        (let* ((blast   (ics-compute-org-dred-blast-radius after-edges edited-ids))
               (inv-cnt 0)
               (kept    '()))
          (for-each
            (lambda (e)
              (using (en e :- structural-section-slab-entry)
                (if (and (fx= en.tenant-tag tenant-tag)
                         (string=? en.anchor-digest anchor-dig)
                         (not en.is-anchor?)
                         (member en.section-id blast))
                  (begin
                    (set! en.dred-invalidated? #t)
                    (when (and (emmu-direct-arena? p.arena) (fx>= en.arena-slot-id 0))
                      (with-catch (lambda (_) (void))
                        (lambda () (emmu-dred-invalidate-direct! p.arena en.arena-slot-id 1))))
                    (%free-section-entry-gpu! prog en)
                    (set! p.gpu-slab-bytes (max 0 (- p.gpu-slab-bytes en.byte-size)))
                    (set! inv-cnt (fx+ inv-cnt 1)))
                  (set! kept (cons en kept)))))
            p.section-slabs)
          (set! p.section-slabs (reverse kept))
          (when (fx> inv-cnt 0)
            (atomic-fxbox-fetch-add! p.dred-invalidations-b inv-cnt (memory-order acquire-release)))
          inv-cnt)))))

(def (%lookup-section-slab
       (p : structural-kv-pool)
       (track : :symbol)
       (tenant-tag : :fixnum)
       (anchor-dig : :string)
       (content-dig : :string)
       (has-gdn? : :boolean)
       (reordered? : :boolean))
  (let lp ((xs (structural-kv-pool-section-slabs p)))
    (if (null? xs)
      #f
      (let ((e (:- (car xs) structural-section-slab-entry)))
        (if (structural-kv-admit-section-hit?
              track
              (structural-section-slab-entry-tenant-tag e) tenant-tag
              (structural-section-slab-entry-anchor-digest e) anchor-dig
              (structural-section-slab-entry-content-digest e) content-dig
              (structural-section-slab-entry-dred-invalidated? e)
              has-gdn? reordered?)
          (begin
            (set! (structural-kv-pool-seq p) (fx+ (structural-kv-pool-seq p) 1))
            (set! (structural-section-slab-entry-last-use-seq e) (structural-kv-pool-seq p))
            e)
          (begin
            (when (and (string=? (structural-section-slab-entry-content-digest e) content-dig)
                       (not (fx= (structural-section-slab-entry-tenant-tag e) tenant-tag)))
              (atomic-fxbox-fetch-add! (structural-kv-pool-cross-tenant-rejects-b p) 1 (memory-order acquire-release)))
            (lp (cdr xs))))))))

(def (%store-section-slab!
       (p : structural-kv-pool) prog
       (tenant-tag : :fixnum) (anchor-dig : :string)
       (sec-id : :string) (cdig : :string) (rdig : :string)
       (is-anchor? : :boolean) (toks : :list) (tlen : :fixnum) slab
       (pinned : :list := '()))
  (using (pl p :- structural-kv-pool)
    (let ((bsize (ics-emmu-kv-slab-total-bytes slab)))
      (if (> bsize pl.max-gpu-slab-bytes)
        (begin (ics-free-emmu-kv-slab! prog slab) #f)
        (begin
          (let ev ((g 0))
            (when (and (fx< g 64)
                       (> (+ pl.gpu-slab-bytes bsize) pl.max-gpu-slab-bytes)
                       (%evict-lru-section-slab! pl prog pinned))
              (ev (fx+ g 1))))
          (if (> (+ pl.gpu-slab-bytes bsize) pl.max-gpu-slab-bytes)
            (begin (ics-free-emmu-kv-slab! prog slab) #f)
            (let* ((aslot (if (emmu-direct-arena? pl.arena)
                            (let ((s (fxmodulo pl.next-arena-slot pl.arena-cap)))
                              (set! pl.next-arena-slot (fx+ pl.next-arena-slot 1))
                              (with-catch (lambda (_) (void))
                                (lambda ()
                                  (emmu-publish-direct!
                                    pl.arena s
                                    (%make-spine32 anchor-dig cdig)
                                    (%make-ghost16 cdig)
                                    tenant-tag tlen 0 (if is-anchor? 0 1) s 0)))
                              s)
                            -1))
                   (_sq   (set! pl.seq (fx+ pl.seq 1)))
                   (ent   (make-structural-section-slab-entry
                            aslot tenant-tag anchor-dig sec-id cdig rdig
                            is-anchor? toks tlen slab bsize #f pl.seq)))
              (set! pl.section-slabs (cons ent pl.section-slabs))
              (set! pl.gpu-slab-bytes (+ pl.gpu-slab-bytes bsize))
              ent)))))))


(def (structural-kv-pool-record-hit-mode! pool (mode : :symbol) (blit-ms : :flonum := 0.0) (dred-inv : :fixnum := 0)) => :void
  (when (structural-kv-pool? pool)
    (using (p pool :- structural-kv-pool)
      (set! p.last-hit-mode mode) (set! p.last-blit-ms blit-ms) (set! p.last-dred-inv dred-inv)
      (when (eq? mode 'mode-0-prefix) (atomic-fxbox-fetch-add! p.mode0-hits-b 1 (memory-order acquire-release)))))
  (void))

(def (structural-kv-pool-stats pool) => :list
  (if (not (structural-kv-pool? pool)) '()
    (using (p pool :- structural-kv-pool)
      `((last-hit-mode . ,p.last-hit-mode) (last-blit-ms . ,p.last-blit-ms)
        (last-dred-invalidated . ,p.last-dred-inv) (section-slabs-active . ,(length p.section-slabs))
        (gpu-slab-mb . ,(/ (exact->inexact p.gpu-slab-bytes) 1048576.0))
        (origin-anchors-active . ,(length p.anchor-emkv2s))
        (host-anchor-mb . ,(/ (exact->inexact p.host-anchor-bytes) 1048576.0))
        (mode0-hits . ,(atomic-fxbox-ref p.mode0-hits-b (memory-order acquire)))
        (mode1a-hits . ,(atomic-fxbox-ref p.mode1a-hits-b (memory-order acquire)))
        (mode2-hits . ,(atomic-fxbox-ref p.mode2-hits-b (memory-order acquire)))
        (mode3-hits . ,(atomic-fxbox-ref p.mode3-hits-b (memory-order acquire)))
        (emkv2-anchor-hits . ,(atomic-fxbox-ref p.emkv2-anchor-hits-b (memory-order acquire)))
        (dred-invalidations . ,(atomic-fxbox-ref p.dred-invalidations-b (memory-order acquire)))
        (structural-saved-toks . ,(atomic-fxbox-ref p.structural-saved-toks-b (memory-order acquire)))
        (cross-tenant-rejects . ,(atomic-fxbox-ref p.cross-tenant-rejects-b (memory-order acquire)))
        (gdn-reorder-rejects . ,(atomic-fxbox-ref p.gdn-reorder-rejects-b (memory-order acquire)))
        (faults . ,(atomic-fxbox-ref p.faults-b (memory-order acquire)))))))
