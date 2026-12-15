;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority Trajectory Session Ledger, Incremental Token History Buffer,
;;; Speculative Phase Controller, Monotonic Streaming Seam Publisher, Producer-
;;; Salted Lineage Key Derivation, and Structural Trigger Predicates.
;;;
;;; Strictly ZERO C/FFI imports, ZERO server/runtime imports, ZERO raw mutexes,
;;; ZERO `Any`/`:t` types.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/ops/hash-ops fnv64-mix-u64 fnv64-mix-string)
        "./lineage-pool-core.ss")

(export +lp-default-stream-stride+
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

(def +lp-default-stream-stride+ 4)

;; Per-request speculative phase controller state (O(1) lookup and exact cleanup).
(defstruct spec-phase-ctrl
  ((eff-w           :- :fixnum)
   (hit-streak      :- :fixnum)
   (had-throttle?   :- :boolean)
   (reentry-accepts :- :fixnum)
   (phase-switches  :- :fixnum)
   (t1-ewma-ms      :- :flonum)
   (tw-ewma-ms      :- :flonum))
  final: #t)

;; Per-request incremental cached token history buffer (avoids O(plen) copies per step).
(defstruct req-hist-buf
  ((buf :- :s32vector)
   (len :- :fixnum)
   (cap :- :fixnum))
  final: #t)

;; Authoritative single-authority session ledger binding one `lineage-pool`
;; with serialized per-request cursor, streamed-key, history, phase-ctrl, and opt-out tables.
;; Strict lock hierarchy: `ledger.mu -> pool.mu -> slot.mu`.
(defstruct lineage-session-ledger
  (mu pool spec-ctrl-tbl no-draft-tbl req-hist-tbl pub-cursor-tbl pub-lkey-tbl
   stream-chunks-box closed-b stream-stride)
  final: #t)

(def (lineage-session-create (max-lineages : :fixnum := 32)
                             (ring-cap : :fixnum := 4096)
                             (stream-stride : :fixnum := +lp-default-stream-stride+))
  (let ((stride (if (fx> stream-stride 0) stream-stride +lp-default-stream-stride+)))
    (make-lineage-session-ledger
      (make-completion-fifo-gate 'lineage-session-ledger)
      (lineage-pool-create max-lineages ring-cap)
      (make-hash-table)
      (make-hash-table)
      (make-hash-table)
      (make-hash-table)
      (make-hash-table)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      stride)))

(def (lineage-session-pool (ledger : lineage-session-ledger))
  (lineage-session-ledger-pool ledger))

(def (lineage-session-closed? ledger) => :boolean
  (if (not (lineage-session-ledger? ledger))
    #t
    (or (not (fx= (atomic-fxbox-ref (lineage-session-ledger-closed-b ledger) (memory-order acquire)) 0))
        (lineage-pool-closed? (lineage-session-ledger-pool ledger)))))

;; Exact-once atomic close fence closing both the session ledger and its pool.
(def (lineage-session-close! ledger) => :boolean
  (if (not (lineage-session-ledger? ledger))
    #f
    (if (not (fx= (atomic-fxbox-compare-and-swap! (lineage-session-ledger-closed-b ledger) 0 1 (memory-order acquire-release)) 0))
      #f
      (begin
        (with-completion-fifo-gate (lineage-session-ledger-mu ledger)
          (lineage-session-ledger-spec-ctrl-tbl-set! ledger (make-hash-table))
          (lineage-session-ledger-no-draft-tbl-set! ledger (make-hash-table))
          (lineage-session-ledger-req-hist-tbl-set! ledger (make-hash-table))
          (lineage-session-ledger-pub-cursor-tbl-set! ledger (make-hash-table))
          (lineage-session-ledger-pub-lkey-tbl-set! ledger (make-hash-table))
          (lineage-pool-close! (lineage-session-ledger-pool ledger)))
        #t))))

(def (lineage-session-clear-all! ledger) => :void
  (when (and (lineage-session-ledger? ledger) (not (lineage-session-closed? ledger)))
    (with-completion-fifo-gate (lineage-session-ledger-mu ledger)
      (unless (lineage-session-closed? ledger)
        (lineage-session-ledger-pub-cursor-tbl-set! ledger (make-hash-table))
        (lineage-session-ledger-pub-lkey-tbl-set! ledger (make-hash-table))
        (lineage-session-ledger-req-hist-tbl-set! ledger (make-hash-table))
        (lineage-session-ledger-no-draft-tbl-set! ledger (make-hash-table))
        (lineage-session-ledger-spec-ctrl-tbl-set! ledger (make-hash-table))
        (atomic-fxbox-set! (lineage-session-ledger-stream-chunks-box ledger) 0 (memory-order release))
        (lineage-pool-clear-all! (lineage-session-ledger-pool ledger)))))
  (void))

(def (lineage-session-metrics ledger)
  (let* ((ok? (lineage-session-ledger? ledger))
         (p   (if ok? (lineage-session-ledger-pool ledger) #f)))
    (hash ("hits" (if p (lineage-pool-hits p) 0))
          ("appends" (if p (lineage-pool-appends p) 0))
          ("active_lineages" (if p (lineage-pool-active-lineages p) 0))
          ("stream_chunks"
           (if ok?
             (atomic-fxbox-ref (lineage-session-ledger-stream-chunks-box ledger) (memory-order acquire))
             0))
          ("policy_epoch" (if p (lineage-pool-policy-epoch p) 0))
          ("closed" (if (or (not ok?) (lineage-session-closed? ledger)) #t #f)))))

(def (lineage-session-active-requests ledger) => :fixnum
  (if (not (lineage-session-ledger? ledger))
    0
    (:-
      (with-completion-fifo-gate (lineage-session-ledger-mu ledger)
        (fx+ (hash-length (lineage-session-ledger-pub-cursor-tbl ledger))
             (fx+ (hash-length (lineage-session-ledger-pub-lkey-tbl ledger))
                  (fx+ (hash-length (lineage-session-ledger-req-hist-tbl ledger))
                       (fx+ (hash-length (lineage-session-ledger-no-draft-tbl ledger))
                            (hash-length (lineage-session-ledger-spec-ctrl-tbl ledger)))))))
      :fixnum)))

(def (lineage-session-get-or-init-spec-ctrl! (ledger : lineage-session-ledger)
                                             (rid : :string) (init-w : :fixnum))
  => spec-phase-ctrl
  (:-
    (with-completion-fifo-gate (lineage-session-ledger-mu ledger)
      (let* ((tbl (lineage-session-ledger-spec-ctrl-tbl ledger))
             (existing (hash-get tbl rid)))
        (if existing
          existing
          (let ((created (make-spec-phase-ctrl (fxmax 2 (fxmin 6 init-w)) 0 #f 0 0 0.0 0.0)))
            (unless (lineage-session-closed? ledger)
              (hash-put! tbl rid created))
            created))))
    spec-phase-ctrl))

(def (lineage-session-take-spec-ctrl! (ledger : lineage-session-ledger) (rid : :string))
  => (Maybe spec-phase-ctrl)
  (let ((res
         (with-completion-fifo-gate (lineage-session-ledger-mu ledger)
           (let* ((tbl (lineage-session-ledger-spec-ctrl-tbl ledger))
                  (existing (hash-get tbl rid)))
             (when existing
               (hash-remove! tbl rid))
             existing))))
    (if res (:- res spec-phase-ctrl) #f)))

(def (lineage-session-mark-disable-draft! (ledger : lineage-session-ledger) (rid : :string))
  => :void
  (unless (lineage-session-closed? ledger)
    (with-completion-fifo-gate (lineage-session-ledger-mu ledger)
      (unless (lineage-session-closed? ledger)
        (hash-put! (lineage-session-ledger-no-draft-tbl ledger) rid #t))))
  (void))

(def (lineage-session-draft-disabled? (ledger : lineage-session-ledger) (rid : :string))
  => :boolean
  (:-
    (with-completion-fifo-gate (lineage-session-ledger-mu ledger)
      (if (hash-get (lineage-session-ledger-no-draft-tbl ledger) rid) #t #f))
    :boolean))

(def (lineage-session-cleanup-draft-flag! (ledger : lineage-session-ledger) (rid : :string))
  => :void
  (with-completion-fifo-gate (lineage-session-ledger-mu ledger)
    (hash-remove! (lineage-session-ledger-no-draft-tbl ledger) rid))
  (void))

(def (lineage-session-cleanup-hist! (ledger : lineage-session-ledger) (rid : :string))
  => :void
  (with-completion-fifo-gate (lineage-session-ledger-mu ledger)
    (hash-remove! (lineage-session-ledger-req-hist-tbl ledger) rid))
  (void))

(def (lineage-session-cleanup-request! (ledger : lineage-session-ledger) (rid : :string))
  => :void
  (with-completion-fifo-gate (lineage-session-ledger-mu ledger)
    (hash-remove! (lineage-session-ledger-pub-cursor-tbl ledger) rid)
    (hash-remove! (lineage-session-ledger-pub-lkey-tbl ledger) rid)
    (hash-remove! (lineage-session-ledger-no-draft-tbl ledger) rid)
    (hash-remove! (lineage-session-ledger-req-hist-tbl ledger) rid)
    (hash-remove! (lineage-session-ledger-spec-ctrl-tbl ledger) rid))
  (void))

;; Serialized O(1) incremental cached token history buffer sync.
(def (lineage-session-sync-history-s32! (ledger : lineage-session-ledger)
                                        (rid : :string)
                                        (pvec : :vector)
                                        (gen-ids : :list)
                                        (max-tokens : :fixnum)
                                        (has-contract? : :boolean))
  (let* ((plen (vector-length pvec))
         (glen (length gen-ids))
         (tot  (fx+ plen glen)))
    (with-completion-fifo-gate (lineage-session-ledger-mu ledger)
      (let* ((tbl (lineage-session-ledger-req-hist-tbl ledger))
             (hb  (hash-get tbl rid)))
        (if (and hb
                 (not has-contract?)
                 (using (h hb :- req-hist-buf)
                   (and (fx<= tot h.cap) (fx>= tot h.len))))
          (using (h hb :- req-hist-buf)
            (let ((delta (fx- tot h.len)))
              (when (fx> delta 0)
                (let fill ((xs gen-ids :- :list) (idx (fx- tot 1) :- :fixnum) (rem delta :- :fixnum))
                  (when (and (pair? xs) (fx> rem 0))
                    (s32vector-set! h.buf idx (car xs))
                    (fill (cdr xs) (fx- idx 1) (fx- rem 1))))
                (set! h.len tot)))
            (values h.buf tot))
          (let* ((cap (fxmax (fx+ plen (fxmax 0 max-tokens) 32) (fx+ tot 32)))
                 (buf (make-s32vector cap 0)))
            (let lp1 ((i 0 :- :fixnum))
              (when (fx< i plen)
                (s32vector-set! buf i (vector-ref pvec i))
                (lp1 (fx+ i 1))))
            (let lp2 ((xs gen-ids :- :list) (idx (fx- tot 1) :- :fixnum))
              (when (pair? xs)
                (s32vector-set! buf idx (car xs))
                (lp2 (cdr xs) (fx- idx 1))))
            (unless (lineage-session-closed? ledger)
              (hash-put! tbl rid (make-req-hist-buf buf tot cap)))
            (values buf tot)))))))

;; Cursor-tracked verified-only streaming publication with exact single-token
;; bigram seam overlap `[max(0, prev-cursor - 1), cur-step)`.
(def (lineage-session-publish-stream-chunk! (ledger : lineage-session-ledger)
                                            (rid : :string)
                                            (lkey : :integer)
                                            (cur-step : :fixnum)
                                            (gen-ids : :list)) => :fixnum
  (if (or (lineage-session-closed? ledger)
          (<= lkey 0)
          (null? gen-ids)
          (fx<= cur-step 0))
    0
    (let ((stride (lineage-session-ledger-stream-stride ledger))
          (avail  (length gen-ids)))
      (:-
        (with-completion-fifo-gate (lineage-session-ledger-mu ledger)
          (if (lineage-session-closed? ledger)
            0
            (let* ((ctbl     (lineage-session-ledger-pub-cursor-tbl ledger))
                   (prev-pub (:- (or (hash-get ctbl rid) 0) :fixnum)))
              (if (fx< (fx- cur-step prev-pub) stride)
                0
                (let* ((start (if (fx> prev-pub 0) (fx- prev-pub 1) 0))
                       (n     (fx- cur-step start)))
                  (if (or (fx< n 2) (fx> n avail) (fx> cur-step avail))
                    0
                    (let ((buf (make-s32vector n 0)))
                      (let fill ((xs gen-ids :- :list) (idx (fx- n 1) :- :fixnum))
                        (when (and (pair? xs) (fx>= idx 0))
                          (s32vector-set! buf idx (car xs))
                          (fill (cdr xs) (fx- idx 1))))
                      (let ((written (lineage-pool-append! (lineage-session-ledger-pool ledger) lkey buf n 1)))
                        (when (fx> written 0)
                          (hash-put! ctbl rid cur-step)
                          (hash-put! (lineage-session-ledger-pub-lkey-tbl ledger) rid lkey)
                          (atomic-fxbox-fetch-add! (lineage-session-ledger-stream-chunks-box ledger)
                                                   1 (memory-order relaxed)))
                        written))))))))
        :fixnum))))

;; Publish one unbroken contiguous trajectory `[prompt_tail(<=6), gen_ids]`
;; capped at the last 1024 generated tokens and clean per-request session tables.
;; On aborted completion (`aborted? = #t`), evicts any uncommitted mid-stream
;; chunks previously streamed under this request's lineage key.
(def (lineage-session-publish-trajectory! (ledger : lineage-session-ledger)
                                          (rid : :string)
                                          (lkey : :integer)
                                          pvec
                                          (plen : :fixnum)
                                          (ordered-ids : :list)
                                          (allow-publish? : :boolean)
                                          (aborted? : :boolean := #f)) => :fixnum
  (let ((streamed-lkey
         (with-completion-fifo-gate (lineage-session-ledger-mu ledger)
           (let ((sk (hash-get (lineage-session-ledger-pub-lkey-tbl ledger) rid)))
             (hash-remove! (lineage-session-ledger-pub-cursor-tbl ledger) rid)
             (hash-remove! (lineage-session-ledger-pub-lkey-tbl ledger) rid)
             (hash-remove! (lineage-session-ledger-no-draft-tbl ledger) rid)
             (hash-remove! (lineage-session-ledger-req-hist-tbl ledger) rid)
             sk))))
    (when (and aborted? (integer? streamed-lkey) (> streamed-lkey 0))
      (lineage-pool-evict! (lineage-session-ledger-pool ledger) streamed-lkey)))
  (if (or (lineage-session-closed? ledger)
          (not allow-publish?)
          aborted?
          (<= lkey 0)
          (null? ordered-ids))
    0
    (let* ((n-tot   (length ordered-ids))
           (cap-gen 1024)
           (full?   (fx<= n-tot cap-gen))
           (n-ptail (if (and full? (vector? pvec) (fx> plen 0))
                      (fxmin 6 (fxmin plen (vector-length pvec)))
                      0))
           (p-start (if (fx> n-ptail 0) (fx- plen n-ptail) 0))
           (g-skip  (if full? 0 (fx- n-tot cap-gen)))
           (n-gen   (if full? n-tot cap-gen))
           (span-n  (fx+ n-ptail n-gen)))
      (if (fx< span-n 2)
        0
        (let* ((gen-src (if (fx= g-skip 0)
                          ordered-ids
                          (let drop ((xs ordered-ids :- :list) (k g-skip :- :fixnum))
                            => :list
                            (if (or (null? xs) (fx<= k 0)) xs (drop (cdr xs) (fx- k 1))))))
               (buf (make-s32vector span-n 0)))
          (let fp ((i 0 :- :fixnum))
            (when (fx< i n-ptail)
              (s32vector-set! buf i (:- (vector-ref pvec (fx+ p-start i)) :fixnum))
              (fp (fx+ i 1))))
          (let fg ((xs gen-src :- :list) (i 0 :- :fixnum))
            (when (and (pair? xs) (fx< i n-gen))
              (s32vector-set! buf (fx+ n-ptail i) (:- (car xs) :fixnum))
              (fg (cdr xs) (fx+ i 1))))
          (lineage-pool-append! (lineage-session-ledger-pool ledger) lkey buf span-n 1))))))

(def (lineage-session-publish-recent-slice! (ledger : lineage-session-ledger)
                                            (lkey : :integer)
                                            (gen-ids : :list)
                                            (max-k : :fixnum)) => :fixnum
  (if (or (lineage-session-closed? ledger)
          (<= lkey 0)
          (null? gen-ids)
          (fx<= max-k 1))
    0
    (let* ((take-rev
            (let lp ((xs gen-ids :- :list) (k max-k :- :fixnum) (acc '() :- :list))
              => :list
              (if (or (null? xs) (fx<= k 0))
                acc
                (lp (cdr xs) (fx- k 1) (cons (car xs) acc)))))
           (n (length take-rev)))
      (if (fx< n 2)
        0
        (let ((buf (make-s32vector n 0)))
          (let fill ((xs take-rev :- :list) (i 0 :- :fixnum))
            (when (pair? xs)
              (s32vector-set! buf i (car xs))
              (fill (cdr xs) (fx+ i 1))))
          (lineage-pool-append! (lineage-session-ledger-pool ledger) lkey buf n 1))))))

(def (lineage-session-publish-prompt-gen-seam! (ledger : lineage-session-ledger)
                                               (lkey : :integer)
                                               pvec
                                               (plen : :fixnum)
                                               (gen-ids : :list)
                                               (max-gen : :fixnum := 8)) => :fixnum
  (if (or (lineage-session-closed? ledger)
          (<= lkey 0)
          (null? gen-ids)
          (not (vector? pvec))
          (fx<= plen 0)
          (fx<= max-gen 0))
    0
    (let* ((gen-fwd (reverse gen-ids))
           (n-gen   (fxmin max-gen (length gen-fwd)))
           (n-ptail (fxmin 4 (fxmin plen (vector-length pvec))))
           (p-start (fx- plen n-ptail))
           (n-tot   (fx+ n-ptail n-gen)))
      (if (fx< n-tot 2)
        0
        (let ((buf (make-s32vector n-tot 0)))
          (let fp ((i 0))
            (when (fx< i n-ptail)
              (s32vector-set! buf i (:- (vector-ref pvec (fx+ p-start i)) :fixnum))
              (fp (fx+ i 1))))
          (let fg ((xs gen-fwd :- :list) (i 0 :- :fixnum))
            (when (and (pair? xs) (fx< i n-gen))
              (s32vector-set! buf (fx+ n-ptail i) (:- (car xs) :fixnum))
              (fg (cdr xs) (fx+ i 1))))
          (lineage-pool-append! (lineage-session-ledger-pool ledger) lkey buf n-tot 1))))))

;; Salt lineage key with producer/scope digest so distinct producers never alias.
(def (salt-lineage-key-with-producer (base-key : :integer) (prod-key : :string))
  => :integer
  (let ((h (fnv64-mix-string (bitwise-and base-key #xffffffffffffffff) prod-key)))
    (if (> h 0) h 1)))

;; Unsigned 64-bit FNV-1a chain mix across emitted per-token raw FP32 logit digests.
(def (fnv64-chain (acc : :integer) (val : :integer))
  => :integer
  (fnv64-mix-u64 acc val))

(def (structural-trigger-piece? (piece : :string))
  => :boolean
  (let ((n (string-length piece)))
    (let lp ((i 0 :- :fixnum))
      => :boolean
      (if (fx>= i n)
        #f
        (let ((ch (string-ref piece i)))
          (if (or (char=? ch #\{) (char=? ch #\}) (char=? ch #\")
                  (char=? ch #\:) (char=? ch #\,) (char=? ch #\[)
                  (char=? ch #\]) (char=? ch #\=) (char=? ch #\newline)
                  (char=? ch #\#))
            #t
            (lp (fx+ i 1))))))))

(def (hard-json-anchor-piece? (piece : :string))
  => :boolean
  (let ((n (string-length piece)))
    (let lp ((i 0 :- :fixnum))
      => :boolean
      (if (fx>= i n)
        #f
        (let ((ch (string-ref piece i)))
          (if (or (char=? ch #\{) (char=? ch #\") (char=? ch #\:))
            #t
            (lp (fx+ i 1))))))))
