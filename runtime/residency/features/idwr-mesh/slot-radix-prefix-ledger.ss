;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-mesh/slot-radix-prefix-ledger
;;;
;;; Constitutional Law 26 (`RC-1a..1d`, `SAC-22`, `SAC-25`) Live Multi-Branch
;;; Host-RAM Radix-Prefix Ledger for IDWR Serving:
;;;   - Holds strictly bounded (`<= max-branches`) Host-RAM prompt-prefix &
;;;     stratum-boundary metadata (`0 B` GPU memory overhead),
;;;   - Enforces strict fail-closed `(slot-id, epoch)` scope isolation via
;;;     `radix-ledger-branch-lookup-admissible?` (`cross-scope-hits == 0` always),
;;;   - Preserves conversational stratum boundaries across `M-Cone` turns and
;;;     multi-branch topic switches, projecting surviving boundaries into
;;;     attached `CertifiedSuper32` hardware `anchor_mask` (`0` GPU waves,
;;;     `0` tape invalidations).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw mutexes, ZERO raw boxes.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability
                 host-console-error-port)
        (only-in :tao3k/kontinuum/std/algorithms/serving-acceleration-policy
                 radix-ledger-branch-lookup-admissible?
                 radix-slab-spill-admissible?
                 radix-slab-restore-admissible?)
        (only-in :tao3k/kontinuum/runtime/decode/device-program
                 gpu-prog-oopp-compacted?
                 gpu-prog-restore-oopp-cursors!)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/silicon-bridge
                 ics-discover-gpu-topology
                 ics-gpu-topology-attn-layers
                 ics-gpu-topology-has-gdn-layers?)
        (only-in "../../epistemic-emmu-kv-slab-codec.ss"
                 ics-emmu-kv-checkpoint-admissible?
                 ics-layer-checkpoint-span
                 ics-physical-emmu-kv-bundle-byte-size
                 ics-capture-physical-emmu-kv-bundle!
                 ics-free-physical-emmu-kv-bundle!
                 ics-encode-physical-emmu-kv-bundle
                 ics-direct-live-mount-emkv2-transient!)
        "slot-natural-fork-bridge.ss")

(export
  (struct-out radix-prefix-branch-entry)
  (struct-out radix-prefix-slab-entry)
  (struct-out slot-radix-prefix-ledger)
  create-slot-radix-prefix-ledger
  slot-radix-prefix-ledger-clear!
  slot-radix-prefix-ledger-record-and-project!
  slot-radix-prefix-ledger-sync-anchors!
  slot-radix-prefix-ledger-maybe-spill-live!
  slot-radix-prefix-ledger-try-restore-slab!
  slot-radix-prefix-ledger-stats)

(def +radix-ledger-max-prefix-toks+      2048)
(def +radix-slab-default-max-host-bytes+ 268435456) ;; 256 MiB bounded Host-RAM slab pool (`0 B` GPU)
(def +radix-slab-max-single-bytes+       134217728) ;; 128 MiB single branch slab cap
(def +radix-slab-min-tokens+             96)
(def +radix-slab-min-restore-tokens+     64)
(def +radix-slab-min-divergence+         32)

(defstruct radix-prefix-branch-entry
  ((slot-id      : :fixnum)
   (epoch        : :fixnum)
   (toks         : :list)
   (boundaries   : :list)
   (last-use-seq : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#radix-prefix-branch-entry)

(defstruct radix-prefix-slab-entry
  ((slot-id      : :fixnum)
   (epoch        : :fixnum)
   (toks         : :list)
   (slab-len     : :fixnum)
   (rewindable?  : :boolean)
   (raw-u8       : :u8vector)
   (byte-size    : :integer)
   (last-use-seq : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#radix-prefix-slab-entry)

(defstruct slot-radix-prefix-ledger
  ((max-branches          : :fixnum)
   (seq                   : :fixnum)
   (branches              : :list)
   (max-slab-host-bytes   : :integer)
   (slabs                 : :list)
   (slab-host-bytes       : :integer)
   lcp-hits-b
   cross-scope-rejects-b
   cross-scope-hits-b
   evictions-b
   anchors-pinned-b
   slab-spills-b
   slab-restores-b
   slab-tokens-saved-b
   slab-evictions-b
   slab-faults-b)
  transparent: #t
  final: #t
  id: tao3k/kontinuum#slot-radix-prefix-ledger)

(def (create-slot-radix-prefix-ledger
       (max-branches : :fixnum := 16)
       (max-slab-host-bytes : :integer := +radix-slab-default-max-host-bytes+))
  => slot-radix-prefix-ledger
  (make-slot-radix-prefix-ledger
    (fxmax 1 max-branches) 0 '()
    (max 0 max-slab-host-bytes) '() 0
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

(def (%take-bounded (xs : :list) (lim : :fixnum)) => :list
  (let lp ((r xs) (k lim) (acc '()))
    (if (or (fx<= k 0) (null? r))
      (reverse acc)
      (lp (cdr r) (fx- k 1) (cons (car r) acc)))))

(def (%list-lcp (a : :list) (b : :list)) => :fixnum
  (let lp ((xs a) (ys b) (k 0 :- :fixnum)) => :fixnum
    (if (or (null? xs) (null? ys))
      k
      (if (fx= (:- (car xs) :fixnum) (:- (car ys) :fixnum))
        (lp (cdr xs) (cdr ys) (fx+ k 1))
        k))))

(def (%merge-boundaries (a : :list) (b : :list) (lim : :fixnum)) => :list
  (def (ins (x : :fixnum) (xs : :list)) => :list
    (cond
      ((null? xs) (list x))
      ((fx< x (:- (car xs) :fixnum)) (cons x xs))
      ((fx= x (:- (car xs) :fixnum)) xs)
      (else (cons (car xs) (ins x (cdr xs))))))
  (let lp ((xs (append a b)) (acc '()))
    (if (null? xs)
      acc
      (let ((v (car xs)))
        (lp (cdr xs)
            (if (and (fixnum? v) (fx> (:- v :fixnum) 0) (fx< (:- v :fixnum) lim))
              (ins (:- v :fixnum) acc)
              acc))))))

(def (%evict-lru-branch (xs : :list)) => :list
  (if (null? xs)
    '()
    (let* ((min-e (let lp ((r (cdr xs)) (best (car xs)))
                    (if (null? r)
                      best
                      (let ((cur (car r)))
                        (lp (cdr r)
                            (if (fx< (radix-prefix-branch-entry-last-use-seq cur)
                                     (radix-prefix-branch-entry-last-use-seq best))
                              cur
                              best)))))))
      (let rm ((r xs) (acc '()) (dropped? #f))
        (if (null? r)
          (reverse acc)
          (if (and (not dropped?) (eq? (car r) min-e))
            (rm (cdr r) acc #t)
            (rm (cdr r) (cons (car r) acc) dropped?)))))))

(def (slot-radix-prefix-ledger-clear! ledger) => :fixnum
  (if (not (slot-radix-prefix-ledger? ledger))
    0
    (using (lg ledger :- slot-radix-prefix-ledger)
      (let ((n  (length lg.branches))
            (ns (length lg.slabs)))
        (when (fx> n 0)
          (set! lg.branches '())
          (atomic-fxbox-fetch-add! lg.evictions-b n (memory-order acquire-release)))
        (when (fx> ns 0)
          (set! lg.slabs '())
          (set! lg.slab-host-bytes 0)
          (atomic-fxbox-fetch-add! lg.slab-evictions-b ns (memory-order acquire-release)))
        n))))

;; Record current turn's prompt prefix & stratum boundaries in Host-RAM (`0 B` GPU),
;; finding the longest same-`(slot, epoch)` prefix match under Law 26 `SAC-25`.
;; Returns `(values merged-boundaries best-lcp)`.
(def (slot-radix-prefix-ledger-record-and-project!
       (ledger : slot-radix-prefix-ledger)
       (req-slot : :fixnum) (live-slot : :fixnum)
       (req-epoch : :fixnum) (live-epoch : :fixnum)
       (prompt-toks : :list) (extra-boundaries : :list)
       (saved-toks : :fixnum) (total-toks : :fixnum)
       (evict-pending? : :boolean))
  (using (lg ledger :- slot-radix-prefix-ledger)
    (let* ((pfx     (%take-bounded prompt-toks +radix-ledger-max-prefix-toks+))
           (cur-len (length lg.branches))
           (best-e  #f)
           (best-l  0))
      (when (pair? pfx)
        (for-each
          (lambda (e)
            (let ((lcp (%list-lcp (radix-prefix-branch-entry-toks e) pfx)))
              (when (fx> lcp 0)
                (let ((esl (radix-prefix-branch-entry-slot-id e))
                      (eep (radix-prefix-branch-entry-epoch e)))
                  (if (radix-ledger-branch-lookup-admissible?
                        req-slot esl req-epoch eep lcp total-toks evict-pending?
                        lg.max-branches cur-len)
                    (when (fx> lcp best-l)
                      (set! best-l lcp)
                      (set! best-e e))
                    (when (or (not (fx= req-slot esl)) (not (fx= req-epoch eep)))
                      (atomic-fxbox-fetch-add! lg.cross-scope-rejects-b 1 (memory-order acquire-release))))))))
          lg.branches))
      (when (fx> best-l 0)
        (atomic-fxbox-fetch-add! lg.lcp-hits-b 1 (memory-order acquire-release)))
      (let* ((inherited (if best-e (radix-prefix-branch-entry-boundaries best-e) '()))
             (bnds      (%merge-boundaries extra-boundaries
                                           (if (fx> saved-toks 0) (cons saved-toks inherited) inherited)
                                           total-toks)))
        (when (and (not evict-pending?) (fx> req-slot 0) (fx= req-slot live-slot)
                   (fx>= req-epoch 0) (fx= req-epoch live-epoch) (pair? pfx))
          (set! lg.seq (fx+ lg.seq 1))
          (let ((new-e (make-radix-prefix-branch-entry req-slot req-epoch pfx bnds lg.seq)))
            (if (and best-e (fx= best-l (length (radix-prefix-branch-entry-toks best-e))))
              ;; Monotonic extension of the same branch: replace in place (0 extra slots).
              (set! lg.branches
                    (cons new-e (let rm ((r lg.branches) (acc '()))
                                  (if (null? r) (reverse acc)
                                    (if (eq? (car r) best-e)
                                      (rm (cdr r) acc)
                                      (rm (cdr r) (cons (car r) acc)))))))
              (begin
                (when (fx>= (length lg.branches) lg.max-branches)
                  (set! lg.branches (%evict-lru-branch lg.branches))
                  (atomic-fxbox-fetch-add! lg.evictions-b 1 (memory-order acquire-release)))
                (set! lg.branches (cons new-e lg.branches))))))
        (values bnds (fxmax saved-toks best-l))))))

(def (slot-radix-prefix-ledger-sync-anchors!
       ledger c4-opt
       (req-slot : :fixnum) (live-slot : :fixnum)
       (req-epoch : :fixnum) (live-epoch : :fixnum)
       (prompt-toks : :list) (extra-boundaries : :list)
       (saved-toks : :fixnum) (total-toks : :fixnum)
       (evict-pending? : :boolean)
       (max-anchors : :fixnum := 16)) => :fixnum
  (if (not (slot-radix-prefix-ledger? ledger))
    (slot-natural-fork-sync-stratum-anchors!
      c4-opt extra-boundaries saved-toks total-toks max-anchors
      req-slot: req-slot live-slot: live-slot
      req-epoch: req-epoch live-epoch: live-epoch
      evict-pending?: evict-pending?)
    (let-values (((bnds _lcp)
                  (slot-radix-prefix-ledger-record-and-project!
                    ledger req-slot live-slot req-epoch live-epoch
                    prompt-toks extra-boundaries saved-toks total-toks evict-pending?)))
      (let ((pinned (slot-natural-fork-sync-stratum-anchors!
                      c4-opt bnds saved-toks total-toks max-anchors
                      req-slot: req-slot live-slot: live-slot
                      req-epoch: req-epoch live-epoch: live-epoch
                      evict-pending?: evict-pending?)))
        (atomic-fxbox-set! (slot-radix-prefix-ledger-anchors-pinned-b ledger)
                           pinned (memory-order release))
        pinned))))

(def (%slab-record-fault! (lg : slot-radix-prefix-ledger) (label : :string) err) => :void
  (atomic-fxbox-fetch-add! (slot-radix-prefix-ledger-slab-faults-b lg) 1 (memory-order acquire-release))
  (display (string-append "[slot-radix-prefix-ledger] " label " fault: ") (host-console-error-port))
  (display-exception err (host-console-error-port))
  (void))

(def (%topo-origin-rewindable? topo (tok-len : :fixnum)) => :boolean
  (if (ics-gpu-topology-has-gdn-layers? topo)
    #f
    (let* ((layers (ics-gpu-topology-attn-layers topo))
           (nl     (vector-length layers)))
      (let lp ((i 0))
        (if (fx>= i nl)
          #t
          (let-values (((sp-st _sp-len) (ics-layer-checkpoint-span (vector-ref layers i) tok-len)))
            (if (fx= sp-st 0)
              (lp (fx+ i 1))
              #f)))))))

(def (%evict-lru-slab! (lg : slot-radix-prefix-ledger)) => :boolean
  (using (l lg :- slot-radix-prefix-ledger)
    (if (null? l.slabs)
      #f
      (let* ((victim (let lp ((r (cdr l.slabs)) (best (car l.slabs)))
                       (if (null? r)
                         best
                         (let ((cur (car r)))
                           (lp (cdr r)
                               (if (fx< (radix-prefix-slab-entry-last-use-seq cur)
                                        (radix-prefix-slab-entry-last-use-seq best))
                                 cur
                                 best))))))
             (vbytes (radix-prefix-slab-entry-byte-size victim)))
        (set! l.slabs
              (let rm ((r l.slabs) (acc '()) (dropped? #f))
                (if (null? r)
                  (reverse acc)
                  (if (and (not dropped?) (eq? (car r) victim))
                    (rm (cdr r) acc #t)
                    (rm (cdr r) (cons (car r) acc) dropped?)))))
        (set! l.slab-host-bytes (max 0 (- l.slab-host-bytes vbytes)))
        (atomic-fxbox-fetch-add! l.slab-evictions-b 1 (memory-order acquire-release))
        #t))))

(def (%find-identical-slab (slabs : :list) (slot-id : :fixnum) (epoch : :fixnum)
                           (toks : :list) (tok-len : :fixnum))
  (let lp ((r slabs))
    (if (null? r)
      #f
      (let ((e (:- (car r) radix-prefix-slab-entry)))
        (if (and (fx= (radix-prefix-slab-entry-slot-id e) slot-id)
                 (fx= (radix-prefix-slab-entry-epoch e) epoch)
                 (fx= (radix-prefix-slab-entry-slab-len e) tok-len)
                 (fx= (%list-lcp (radix-prefix-slab-entry-toks e) toks) tok-len))
          e
          (lp (cdr r)))))))

;; Law 26/27 (`SAC-28a`): Spill live GPU KV + GDN recurrent state into ONE bounded Host-RAM
;; `"EMKV2"` `u8vector` (`0 B` persistent GPU overhead) strictly on branch divergence
;; (`live-kv-len - live-lcp >= 32`) under nominal host pressure.
(def (slot-radix-prefix-ledger-maybe-spill-live!
       ledger prog
       (req-slot : :fixnum) (live-slot : :fixnum) (epoch : :fixnum)
       (nominal? : :boolean) (live-ok? : :boolean) (evict-pending? : :boolean)
       (has-rec? : :boolean) (eph-tail : :fixnum)
       (live-toks : :list) (live-kv-len : :fixnum) (live-lcp : :fixnum)) => :boolean
  (if (or (not (slot-radix-prefix-ledger? ledger))
          (not prog)
          (not (fx> req-slot 0))
          (not (fx= req-slot live-slot))
          (fx< epoch 0)
          (and has-rec? (not (fx= eph-tail 0)))
          (fx< live-kv-len +radix-slab-min-tokens+)
          (fx< (fx- live-kv-len live-lcp) +radix-slab-min-divergence+)
          (not (fx= (length live-toks) live-kv-len)))
    #f
    (using (lg ledger :- slot-radix-prefix-ledger)
      (let ((dup (%find-identical-slab lg.slabs req-slot epoch live-toks live-kv-len)))
        (if dup
          (begin
            (set! lg.seq (fx+ lg.seq 1))
            (set! (radix-prefix-slab-entry-last-use-seq dup) lg.seq)
            #t)
          (with-catch
            (lambda (e) (%slab-record-fault! lg "spill" e) #f)
            (lambda ()
              (let* ((comp? (and (gpu-prog-oopp-compacted? prog) #t))
                     (topo  (ics-discover-gpu-topology prog)))
                (if (not (ics-emmu-kv-checkpoint-admissible? topo live-kv-len))
                  #f
                  (let ((est-b (ics-physical-emmu-kv-bundle-byte-size prog topo live-kv-len)))
                    (if (not (radix-slab-spill-admissible?
                               nominal? live-ok? comp? evict-pending? has-rec? eph-tail
                               live-kv-len live-lcp est-b
                               +radix-slab-max-single-bytes+ lg.max-slab-host-bytes
                               +radix-slab-min-tokens+ +radix-slab-min-divergence+))
                      #f
                      (let ((bnd #f)
                            (raw #f))
                        (dynamic-wind
                          void
                          (lambda ()
                            (set! bnd (ics-capture-physical-emmu-kv-bundle! prog topo 0 live-kv-len))
                            (set! raw (ics-encode-physical-emmu-kv-bundle prog topo bnd live-toks)))
                          (lambda ()
                            (when bnd (ics-free-physical-emmu-kv-bundle! prog bnd))))
                        (let ((rlen (if (u8vector? raw) (u8vector-length raw) 0)))
                          (if (or (<= rlen 0) (> rlen lg.max-slab-host-bytes))
                            #f
                            (begin
                              (let ev ((guard 0))
                                (when (and (fx< guard 64)
                                           (> (+ lg.slab-host-bytes rlen) lg.max-slab-host-bytes)
                                           (%evict-lru-slab! lg))
                                  (ev (fx+ guard 1))))
                              (if (> (+ lg.slab-host-bytes rlen) lg.max-slab-host-bytes)
                                #f
                                (begin
                                  (set! lg.seq (fx+ lg.seq 1))
                                  (set! lg.slabs
                                        (cons (make-radix-prefix-slab-entry
                                                req-slot epoch live-toks live-kv-len
                                                (%topo-origin-rewindable? topo live-kv-len)
                                                raw rlen lg.seq)
                                              lg.slabs))
                                  (set! lg.slab-host-bytes (+ lg.slab-host-bytes rlen))
                                  (atomic-fxbox-fetch-add! lg.slab-spills-b 1 (memory-order acquire-release))
                                  #t)))))))))))))))))

;; Law 26/27 (`SAC-28b`): Direct-to-Live 1-CB Zero-Duplicate-Snapshot restore from bounded
;; Host-RAM `"EMKV2"` slab (`0 B` persistent GPU overhead) when strictly beating live reuse.
;; Returns restored prefix token count `k > 0`, or `0` fail-closed.
(def (slot-radix-prefix-ledger-try-restore-slab!
       ledger prog
       (req-slot : :fixnum) (epoch : :fixnum) (evict-pending? : :boolean)
       (pids : :list) (n-pids : :fixnum) (live-reuse-len : :fixnum)
       (has-rec? : :boolean)) => :fixnum
  (if (or (not (slot-radix-prefix-ledger? ledger)) (not prog) (null? pids) (fx<= n-pids 1))
    0
    (using (lg ledger :- slot-radix-prefix-ledger)
      (if (null? lg.slabs)
        0
        (let ((best-e #f)
              (best-k 0))
          (for-each
            (lambda (e)
              (let* ((se   (:- e radix-prefix-slab-entry))
                     (slen (radix-prefix-slab-entry-slab-len se))
                     (lcp  (fxmin (fx- n-pids 1)
                                  (fxmin slen (%list-lcp (radix-prefix-slab-entry-toks se) pids)))))
                (when (fx> lcp 0)
                  (let ((esl (radix-prefix-slab-entry-slot-id se))
                        (eep (radix-prefix-slab-entry-epoch se)))
                    (if (radix-slab-restore-admissible?
                          req-slot esl epoch eep evict-pending?
                          has-rec? (radix-prefix-slab-entry-rewindable? se)
                          slen lcp live-reuse-len n-pids +radix-slab-min-restore-tokens+)
                      (when (fx> lcp best-k)
                        (set! best-k lcp)
                        (set! best-e se))
                      (when (or (not (fx= req-slot esl)) (not (fx= epoch eep)))
                        (atomic-fxbox-fetch-add! lg.cross-scope-rejects-b 1 (memory-order acquire-release))))))))
            lg.slabs)
          (if (or (not best-e) (fx<= best-k 0))
            0
            (with-catch
              (lambda (e) (%slab-record-fault! lg "restore" e) 0)
              (lambda ()
                (let* ((topo  (ics-discover-gpu-topology prog))
                       (raw   (radix-prefix-slab-entry-raw-u8 best-e))
                       (stoks (radix-prefix-slab-entry-toks best-e)))
                  (let-values (((m-ok? _tb)
                                (ics-direct-live-mount-emkv2-transient! prog topo raw stoks)))
                    (if (not m-ok?)
                      0
                      (begin
                        (gpu-prog-restore-oopp-cursors! prog best-k #f #f)
                        (set! lg.seq (fx+ lg.seq 1))
                        (set! (radix-prefix-slab-entry-last-use-seq best-e) lg.seq)
                        (atomic-fxbox-fetch-add! lg.slab-restores-b 1 (memory-order acquire-release))
                        (atomic-fxbox-fetch-add! lg.slab-tokens-saved-b best-k (memory-order acquire-release))
                        best-k))))))))))))

(def (slot-radix-prefix-ledger-stats ledger) => :list
  (if (not (slot-radix-prefix-ledger? ledger))
    '()
    (using (lg ledger :- slot-radix-prefix-ledger)
      `((branches-tracked    . ,(length lg.branches))
        (max-branches        . ,lg.max-branches)
        (lcp-hits            . ,(atomic-fxbox-ref lg.lcp-hits-b (memory-order acquire)))
        (cross-scope-rejects . ,(atomic-fxbox-ref lg.cross-scope-rejects-b (memory-order acquire)))
        (cross-scope-hits    . ,(atomic-fxbox-ref lg.cross-scope-hits-b (memory-order acquire)))
        (evictions           . ,(atomic-fxbox-ref lg.evictions-b (memory-order acquire)))
        (anchors-pinned      . ,(atomic-fxbox-ref lg.anchors-pinned-b (memory-order acquire)))
        (slab-count          . ,(length lg.slabs))
        (slab-host-mb        . ,(/ (exact->inexact lg.slab-host-bytes) 1048576.0))
        (slab-spills         . ,(atomic-fxbox-ref lg.slab-spills-b (memory-order acquire)))
        (slab-restores       . ,(atomic-fxbox-ref lg.slab-restores-b (memory-order acquire)))
        (slab-tokens-saved   . ,(atomic-fxbox-ref lg.slab-tokens-saved-b (memory-order acquire)))
        (slab-evictions      . ,(atomic-fxbox-ref lg.slab-evictions-b (memory-order acquire)))
        (slab-faults         . ,(atomic-fxbox-ref lg.slab-faults-b (memory-order acquire)))))))
