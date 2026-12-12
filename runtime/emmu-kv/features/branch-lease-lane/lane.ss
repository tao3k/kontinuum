;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Bi-Temporal Causal Merkle KV-Prefix Helpers & Wait-Free Branch Lease Table
;;; with 128B-Isolated Packed `(closed-bit | active-ops)` Inline Atomic
;;; Drain-Before-Destroy Lifecycle
;;; (`runtime/emmu-kv/features/branch-lease-lane/lane.ss`).

(import :std/sync/atomic
        :std/sync/completion
        :tao3k/kontinuum/runtime/emmu-kv/transport-single-flight
        :tao3k/kontinuum/runtime/emmu-kv/offheap-lane-planners
        :tao3k/kontinuum/runtime/emmu-kv/branch-steal-table
        "./types.ss")

(export (import: "./types.ss")
        merkle-kv-should-probe?
        merkle-kv-compute-chain
        merkle-kv-first-divergence
        merkle-kv-valid-prefix-len
        merkle-kv-plan-suffix
        merkle-kv-select-best-peer-idx
        +bs-state-free+
        +bs-state-parked+
        +bs-state-running-local+
        +bs-state-stolen-remote+
        +bs-state-completed+
        +bs-state-aborted+
        +bs-st-ok+
        +bs-st-already-claimed+
        +bs-st-stale-epoch+
        +bs-st-dirty+
        +bs-st-not-found+
        +bs-st-lease-expired+
        +bs-st-gen-exhausted+
        branch-lease-table
        branch-lease-table?
        branch-lease-table-n-slots
        branch-lease-table-closed?
        branch-lease-table-active-ops
        open-branch-lease-table!
        close-branch-lease-table!
        branch-lease-word-parts
        branch-lease-slot-word
        branch-lease-park!
        branch-lease-mark-dirty!
        branch-lease-try-local-resume!
        branch-lease-try-steal!
        branch-lease-accept-result!
        branch-lease-cancel-race!
        branch-lease-reclaim-expired!
        branch-lease-stats
        make-branch-lease-lane-iface)

;; --- Bi-Temporal Causal Merkle KV-Prefix Primitives ---

(def (merkle-kv-should-probe? (prompt-tokens : :fixnum)) => :boolean
  (fx= (mkv-should-probe-pure prompt-tokens) 1))

(def (merkle-kv-compute-chain model-digest (quant-mode : :fixnum)
                              zones-u32 digests-u64
                              count: (cnt : :fixnum := -1)
                              out-u8: (out-opt :? :t := #f))
  (let* ((n   (if (fx< cnt 0) (u32vector-length zones-u32) cnt))
         (out (or out-opt (make-u8vector (fx* n 32)))))
    (and (fx= (mkv-compute-chain! model-digest quant-mode n zones-u32 digests-u64 out) 1)
         out)))

(def (merkle-kv-first-divergence (chain-a : :u8vector) (chain-b : :u8vector)
                                 count: (cnt : :fixnum := -1)) => :fixnum
  (let* ((na (fxquotient (u8vector-length chain-a) 32))
         (nb (fxquotient (u8vector-length chain-b) 32))
         (n  (if (fx< cnt 0) (fxmin na nb) cnt)))
    (:- (mkv-first-divergence-pure chain-a chain-b n) :fixnum)))

(def (merkle-kv-valid-prefix-len fact-kts-u64 zones-u32 max-valid-kt dirty-zone-mask
                                 count: (cnt : :fixnum := -1)) => :fixnum
  (let ((n (if (fx< cnt 0) (u64vector-length fact-kts-u64) cnt)))
    (:- (mkv-valid-prefix-len-pure fact-kts-u64 zones-u32 n max-valid-kt dirty-zone-mask) :fixnum)))

;; --- Suffix Planning, Peer Selection & Packed Drain-Before-Destroy Branch Lease Table ---

(def +bs-state-free+          0)
(def +bs-state-parked+        1)
(def +bs-state-running-local+ 2)
(def +bs-state-stolen-remote+ 3)
(def +bs-state-completed+     4)
(def +bs-state-aborted+       5)

(def +bs-st-ok+               0)
(def +bs-st-already-claimed+  1)
(def +bs-st-stale-epoch+      2)
(def +bs-st-dirty+            3)
(def +bs-st-not-found+        4)
(def +bs-st-lease-expired+    5)
(def +bs-st-gen-exhausted+    6)

(def %bst-closed-bit  #x40000000)
(def %bst-active-mask #x3FFFFFFF)

(def (merkle-kv-plan-suffix (total-blocks : :fixnum) (match-len : :fixnum))
  (let ((out (make-u32vector 2)))
    (bs-plan-suffix-pure! total-blocks match-len out)
    (values (:- (u32vector-ref out 0) :fixnum)
            (:- (u32vector-ref out 1) :fixnum))))

(def (merkle-kv-select-best-peer-idx (n : :fixnum) (live-u8 : :u8vector)
                                     (retracted-u8 : :u8vector) match-u32) => :fixnum
  (:- (bs-select-best-peer-pure n live-u8 retracted-u8 match-u32) :fixnum))

;; Sealed branch-lease-table with 128B-isolated packed `(closed-bit | active-ops)`
;; inline atomic lifecycle word + lock-free `Completion` Drain-Before-Destroy.
(defstruct branch-lease-table
  ((ptr         : :t)
   (n-slots     : :fixnum)
   (drain-compl : Completion)
   (pad-a :- :fixnum) (pad-b :- :fixnum) (pad-c :- :fixnum) (pad-d :- :fixnum)
   (pad-e :- :fixnum) (pad-f :- :fixnum) (pad-g :- :fixnum) (pad-h :- :fixnum)
   (lifecycle-word :- :fixnum)
   (pad-i :- :fixnum) (pad-j :- :fixnum) (pad-k :- :fixnum) (pad-l :- :fixnum)
   (pad-m :- :fixnum) (pad-n :- :fixnum) (pad-o :- :fixnum) (pad-p :- :fixnum))
  final: #t)

(def (branch-lease-table-closed? (t : branch-lease-table)) => :boolean
  (not (fx= (fxand (:- (struct-atomic-ref branch-lease-table t lifecycle-word acquire) :fixnum)
                   %bst-closed-bit)
            0)))

(def (branch-lease-table-active-ops (t : branch-lease-table)) => :fixnum
  (fxand (:- (struct-atomic-ref branch-lease-table t lifecycle-word acquire) :fixnum)
         %bst-active-mask))

(def (%bst-try-enter! (t : branch-lease-table)) => :boolean
  (let cas-lp ()
    (let ((cur (:- (struct-atomic-ref branch-lease-table t lifecycle-word acquire) :fixnum)))
      (if (not (fx= (fxand cur %bst-closed-bit) 0))
        #f
        (let* ((nxt  (fx+ cur 1))
               (prev (:- (struct-atomic-cas! branch-lease-table t lifecycle-word cur nxt acquire-release) :fixnum)))
          (if (fx= prev cur) #t (cas-lp)))))))

(def (%bst-exit! (t : branch-lease-table)) => :void
  (let cas-lp ()
    (let* ((cur  (:- (struct-atomic-ref branch-lease-table t lifecycle-word acquire) :fixnum))
           (act  (fxand cur %bst-active-mask))
           (nxt  (fxior (fxand cur %bst-closed-bit) (fxmax 0 (fx- act 1))))
           (prev (:- (struct-atomic-cas! branch-lease-table t lifecycle-word cur nxt acquire-release) :fixnum)))
      (if (fx= prev cur)
        (when (and (not (fx= (fxand nxt %bst-closed-bit) 0))
                   (fx= (fxand nxt %bst-active-mask) 0))
          (completion-try-post! (&branch-lease-table-drain-compl t) 'drained))
        (cas-lp))))
  (void))

(def (%with-open-bst (t : branch-lease-table) (fn : :procedure))
  (unless (%bst-try-enter! t)
    (error "branch-lease-table already closed"))
  (unwind-protect
    (fn (&branch-lease-table-ptr t))
    (%bst-exit! t)))

(def (open-branch-lease-table! (n-slots : :fixnum := 256)) => branch-lease-table
  (let ((p (bs-table-create n-slots)))
    (unless p (error "bs-table-create failed" n-slots))
    (make-branch-lease-table
      p (bs-table-n-slots p) (make-completion 'kont-bst-drain)
      0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0)))

(def (close-branch-lease-table! (t : branch-lease-table)) => :void
  (let ((winner?
         (let cas-lp ()
           (let ((cur (:- (struct-atomic-ref branch-lease-table t lifecycle-word acquire) :fixnum)))
             (if (not (fx= (fxand cur %bst-closed-bit) 0))
               #f
               (let* ((nxt  (fxior cur %bst-closed-bit))
                      (prev (:- (struct-atomic-cas! branch-lease-table t lifecycle-word cur nxt acquire-release) :fixnum)))
                 (if (fx= prev cur)
                   (begin
                     (when (fx= (fxand cur %bst-active-mask) 0)
                       (completion-try-post! (&branch-lease-table-drain-compl t) 'drained))
                     #t)
                   (cas-lp))))))))
    (when winner?
      (completion-wait! (&branch-lease-table-drain-compl t))
      (bs-table-destroy! (&branch-lease-table-ptr t))))
  (void))

(def (branch-lease-word-parts w)
  (values (:- (bs-word-state w) :fixnum)
          (not (fx= (:- (bs-word-dirty w) :fixnum) 0))
          (:- (bs-word-gen w) :fixnum)
          (bs-word-epoch w)))

(def (branch-lease-slot-word (t : branch-lease-table) (slot : :fixnum))
  (%with-open-bst t (lambda (p) (bs-slot-word p slot))))

(def (branch-lease-park! (t : branch-lease-table) (slot : :fixnum) branch-id race-epoch
                         park-kt (min-cut-pos : :fixnum) (block-count : :fixnum)
                         (root32 : :u8vector))
  (%with-open-bst t
    (lambda (p)
      (bs-slot-park! p slot branch-id race-epoch park-kt min-cut-pos block-count root32))))

(def (branch-lease-mark-dirty! (t : branch-lease-table) (slot : :fixnum)) => :fixnum
  (:- (%with-open-bst t (lambda (p) (bs-slot-mark-dirty! p slot))) :fixnum))

(def (branch-lease-try-local-resume! (t : branch-lease-table) (slot : :fixnum) cur-race-epoch)
  (%with-open-bst t (lambda (p) (bs-slot-try-local-resume! p slot cur-race-epoch))))

(def (branch-lease-try-steal! (t : branch-lease-table) (slot : :fixnum)
                              cur-race-epoch deadline-ns)
  (%with-open-bst t (lambda (p) (bs-slot-try-steal! p slot cur-race-epoch deadline-ns))))

(def (branch-lease-accept-result! (t : branch-lease-table) (slot : :fixnum)
                                  (claim-gen : :fixnum) claim-epoch cur-race-epoch
                                  (result-val : :fixnum) result-digest64)
  (%with-open-bst t
    (lambda (p)
      (bs-slot-accept-result! p slot claim-gen claim-epoch cur-race-epoch result-val result-digest64))))

(def (branch-lease-cancel-race! (t : branch-lease-table) (slot : :fixnum) fence-epoch) => :fixnum
  (:- (%with-open-bst t (lambda (p) (bs-slot-cancel-race! p slot fence-epoch))) :fixnum))

(def (branch-lease-reclaim-expired! (t : branch-lease-table) now-ns) => :fixnum
  (:- (%with-open-bst t (lambda (p) (bs-table-reclaim-expired! p now-ns))) :fixnum))

(def (branch-lease-stats (t : branch-lease-table)) => :list
  (:- (%with-open-bst t (lambda (p) (bs-table-stats p))) :list))

(defstruct branch-lease-lane-adapter () final: #t)

(defmethod {should-probe? branch-lease-lane-adapter}
  (lambda (_self prompt-tokens) (merkle-kv-should-probe? prompt-tokens)))

(defmethod {plan-suffix branch-lease-lane-adapter}
  (lambda (_self total-blocks match-len) (merkle-kv-plan-suffix total-blocks match-len)))

(defmethod {open-table! branch-lease-lane-adapter}
  (lambda (_self n-slots) (open-branch-lease-table! n-slots)))

(defmethod {close-table! branch-lease-lane-adapter}
  (lambda (_self t) (close-branch-lease-table! t)))

(defmethod {table-closed? branch-lease-lane-adapter}
  (lambda (_self t) (branch-lease-table-closed? t)))

(defmethod {table-active-ops branch-lease-lane-adapter}
  (lambda (_self t) (branch-lease-table-active-ops t)))

(defmethod {park! branch-lease-lane-adapter}
  (lambda (_self t slot branch-id race-epoch park-kt min-cut-pos block-count root32)
    (branch-lease-park! t slot branch-id race-epoch park-kt min-cut-pos block-count root32)))

(defmethod {mark-dirty! branch-lease-lane-adapter}
  (lambda (_self t slot) (branch-lease-mark-dirty! t slot)))

(defmethod {try-local-resume! branch-lease-lane-adapter}
  (lambda (_self t slot cur-race-epoch) (branch-lease-try-local-resume! t slot cur-race-epoch)))

(defmethod {cancel-race! branch-lease-lane-adapter}
  (lambda (_self t slot fence-epoch) (branch-lease-cancel-race! t slot fence-epoch)))

(defmethod {reclaim-expired! branch-lease-lane-adapter}
  (lambda (_self t now-ns) (branch-lease-reclaim-expired! t now-ns)))

(defmethod {stats branch-lease-lane-adapter}
  (lambda (_self t) (branch-lease-stats t)))

(def (make-branch-lease-lane-iface)
  (BranchLeaseLaneIface (make-branch-lease-lane-adapter)))
