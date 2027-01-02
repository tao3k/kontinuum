;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Distributed `ADR-0074` P2P Cold-Expert Residency Directory
;;; (`runtime/residency/features/expert-mesh/directory.ss`, Lever H6 prep).
;;;
;;; Zero-FFI lock-free `ConcurrentTable` directory tracking peer residency of
;;; MoE experts across `Qwen4-35B-A3B` / `Gemma-4-26B-A4B-it` clusters using the
;;; exact 6-state `ADR-0074` C4 lifecycle, gossiped over Bit-30 `EXPERT_HINT`
;;; fast-RPC frames without touching local `c4-lazy-expert-loader.ss` / C11 files.
;;; Grounded in `ActorFastRpcAndShmArenaSafety.lean` (Thm 10: strict anti-negative-ROI).

(import :std/sync/atomic
        :std/sync/concurrent
        :tao3k/kontinuum/runtime/emmu-kv/features/wire-frame-codec/fast-rpc
        :tao3k/kontinuum/runtime/residency/features/ensemble-host/host)

(export +adr74-cold-mmap+
        +adr74-prefetching+
        +adr74-hot-resident+
        +adr74-pinned-active+
        +adr74-draining+
        +adr74-exported-warm+
        adr74-peer-pullable-state?
        expert-mesh-directory
        expert-mesh-directory?
        new-expert-mesh-directory
        expert-mesh-update!
        expert-mesh-apply-hint!
        expert-mesh-publish-hint!
        expert-mesh-find-warm-peers
        expert-mesh-peer-state
        should-pull-peer-expert?
        should-pull-peer-expert-bytes?
        expert-mesh-stats)

;; Exact 6-state ADR-0074 C4 expert residency enum:
(def +adr74-cold-mmap+     0)
(def +adr74-prefetching+   1)
(def +adr74-hot-resident+  2)
(def +adr74-pinned-active+ 3)
(def +adr74-draining+      4)
(def +adr74-exported-warm+ 5)

;; Only `HOT_RESIDENT` (2) and `EXPORTED_WARM` (5) are safely pull-eligible from peers.
(def (adr74-peer-pullable-state? (st : :fixnum)) => :boolean
  (or (fx= st +adr74-hot-resident+) (fx= st +adr74-exported-warm+)))

(defstruct expert-mesh-directory
  ((local-node-id       : :string)
   (entries             : ConcurrentTable) ;; "model:layer:expert" -> immutable ((node-id . #(state epoch)) ...)
   (warm-replicas       : :t)
   (hints-applied       : :t)
   (hints-stale-ignored : :t))
  final: #t)

(def (new-expert-mesh-directory (local-node-id : :string)) => expert-mesh-directory
  (make-expert-mesh-directory
    local-node-id
    (make-concurrent-table 256 equal? equal?-hash)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

(def (%expert-key (model-id : :string) (layer : :fixnum) (expert-id : :fixnum)) => :string
  (string-append model-id ":" (number->string layer) ":" (number->string expert-id)))

(def (%alist-replace (xs : :list) (nid : :string) new-val) => :list
  (let lp ((cur xs) (acc '()) (found? #f))
    (cond
     ((null? cur)
      (reverse (if found? acc (cons (cons nid new-val) acc))))
     ((equal? (caar cur) nid)
      (lp (cdr cur) (cons (cons nid new-val) acc) #t))
     (else (lp (cdr cur) (cons (car cur) acc) found?)))))

;; Monotonic-epoch atomic update via `concurrent-table-update!`: rejects older
;; out-of-order gossip hints. Returns `#t` if accepted, `#f` if ignored/invalid.
(def (expert-mesh-update! (d : expert-mesh-directory)
                          (model-id : :string) (layer : :fixnum) (expert-id : :fixnum)
                          (adr74-state : :fixnum) epoch (node-id : :string)) => :boolean
  (if (or (fx< adr74-state +adr74-cold-mmap+) (fx> adr74-state +adr74-exported-warm+))
    #f
    (let ((key (%expert-key model-id layer expert-id))
          (accepted? #f)
          (warm-delta 0))
      (concurrent-table-update!
        d.entries key
        (lambda (found? old)
          (set! accepted? #f)
          (set! warm-delta 0)
          (let* ((al   (if (and found? (list? old)) (:- old :list) '()))
                 (prev (assoc node-id al))
                 (pv   (and prev (:- (cdr prev) :vector))))
            (if (and pv (< epoch (vector-ref pv 1)))
              al
              (let ((old-w? (and pv (adr74-peer-pullable-state? (:- (vector-ref pv 0) :fixnum))))
                    (new-w? (adr74-peer-pullable-state? adr74-state)))
                (set! accepted? #t)
                (set! warm-delta (cond ((and (not old-w?) new-w?) 1)
                                       ((and old-w? (not new-w?)) -1)
                                       (else 0)))
                (%alist-replace al node-id (vector adr74-state epoch)))))))
      (if accepted?
        (begin
          (unless (fx= warm-delta 0)
            (atomic-fxbox-fetch-add! d.warm-replicas warm-delta (memory-order relaxed)))
          (atomic-fxbox-fetch-add! d.hints-applied 1 (memory-order relaxed))
          #t)
        (begin
          (atomic-fxbox-fetch-add! d.hints-stale-ignored 1 (memory-order relaxed))
          #f)))))

;; Apply decoded Bit-30 `EXPERT_HINT` payload `#(model-id layer expert-id state epoch node-id)`.
(def (expert-mesh-apply-hint! (d : expert-mesh-directory) (hint : :vector)) => :boolean
  (expert-mesh-update! d
                       (:- (vector-ref hint 0) :string)
                       (:- (vector-ref hint 1) :fixnum)
                       (:- (vector-ref hint 2) :fixnum)
                       (:- (vector-ref hint 3) :fixnum)
                       (vector-ref hint 4)
                       (:- (vector-ref hint 5) :string)))

;; Send a single Bit-30 `EXPERT_HINT` frame to a remote directory actor over mTLS.
(def (expert-mesh-publish-hint! (ehost : ensemble-actor-host) (peer-did : :string)
                                (actor-name : :string) (model-id : :string)
                                (layer : :fixnum) (expert-id : :fixnum)
                                (adr74-state : :fixnum) epoch (node-id : :string)
                                seqno: (seqno : :fixnum := 0)) => :void
  (ensemble-host-send-fast-rpc!
    ehost peer-did
    (encode-fast-rpc-expert-hint actor-name model-id layer expert-id adr74-state epoch
                                 node-id seqno +frpc-flag-oneway+)))

(def (expert-mesh-peer-state (d : expert-mesh-directory)
                             (model-id : :string) (layer : :fixnum) (expert-id : :fixnum)
                             (node-id : :string))
  (let* ((al (concurrent-table-ref d.entries (%expert-key model-id layer expert-id) #f))
         (p  (and (list? al) (assoc node-id (:- al :list)))))
    (and p (cdr p))))

(def (%peer-better? (a : :vector) (b : :vector)) => :boolean
  (let ((sa (:- (vector-ref a 1) :fixnum))
        (sb (:- (vector-ref b 1) :fixnum)))
    (if (fx= sa sb)
      (> (vector-ref a 2) (vector-ref b 2))
      (fx> sa sb))))

(def (%insert-peer (x : :vector) (xs : :list)) => :list
  (if (or (null? xs) (%peer-better? x (:- (car xs) :vector)))
    (cons x xs)
    (cons (car xs) (%insert-peer x (cdr xs)))))

;; Wait-free read returning pull-eligible peers `(#(node-id state epoch) ...)`,
;; preferring `EXPORTED_WARM` (5) over `HOT_RESIDENT` (2), then newer epoch.
(def (expert-mesh-find-warm-peers (d : expert-mesh-directory)
                                  (model-id : :string) (layer : :fixnum) (expert-id : :fixnum)
                                  exclude-node: (exclude :? :string := #f)) => :list
  (let ((al   (concurrent-table-ref d.entries (%expert-key model-id layer expert-id) #f))
        (skip (or exclude d.local-node-id)))
    (if (not (list? al))
      '()
      (let lp ((cur (:- al :list)) (acc '()))
        (if (null? cur)
          acc
          (let* ((nid (:- (caar cur) :string))
                 (v   (:- (cdar cur) :vector))
                 (st  (:- (vector-ref v 0) :fixnum))
                 (ep  (vector-ref v 1)))
            (lp (cdr cur)
                (if (and (not (equal? nid skip)) (adr74-peer-pullable-state? st))
                  (%insert-peer (vector nid st ep) acc)
                  acc))))))))

;; Exact integer anti-negative-ROI pull gate (Lean 4 Thm 10):
;; Pull from peer iff `peer_xfer_ns + peer_rtt_ns < nvme_xfer_ns + nvme_lat_ns`.
(def (should-pull-peer-expert? peer-xfer-ns peer-rtt-ns nvme-xfer-ns nvme-lat-ns) => :boolean
  (< (+ peer-xfer-ns peer-rtt-ns) (+ nvme-xfer-ns nvme-lat-ns)))

;; Bandwidth-parameterized exact integer wrapper (`mbps` in MB/s, latencies in us).
;; `1 MB/s = 1 byte/us`, so `xfer_ns = quotient(bytes * 1000, mbps)`.
(def (should-pull-peer-expert-bytes? expert-bytes peer-mbps peer-rtt-us
                                     nvme-mbps nvme-lat-us) => :boolean
  (cond
   ((or (<= peer-mbps 0) (<= expert-bytes 0)) #f)
   ((<= nvme-mbps 0) #t)
   (else
    (should-pull-peer-expert?
      (quotient (* expert-bytes 1000) peer-mbps)
      (* peer-rtt-us 1000)
      (quotient (* expert-bytes 1000) nvme-mbps)
      (* nvme-lat-us 1000)))))

(def (expert-mesh-stats (d : expert-mesh-directory)) => :list
  `((local-node-id . ,d.local-node-id)
    (keys-tracked . ,(concurrent-table-size d.entries))
    (warm-replicas . ,(atomic-fxbox-ref d.warm-replicas (memory-order acquire)))
    (hints-applied . ,(atomic-fxbox-ref d.hints-applied (memory-order acquire)))
    (hints-stale-ignored . ,(atomic-fxbox-ref d.hints-stale-ignored (memory-order acquire)))))
