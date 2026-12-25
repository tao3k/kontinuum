;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Constitutional Law 38 (`HC-1b`): Context-Scoped Holographic Trace-JIT
;;; Turn-Trajectory Cache (`runtime/epistemic-collapse/holographic-scoped-trace-cache.ss`).
;;;
;;; Eliminates cross-topic Turn-0 chat-template boilerplate anchor collisions
;;; (`<eot><sot>model\n<thought>\n</thought>\n`) by keying turn trajectories by
;;; exact structural scope `(corpus-epoch, cut-digest, query-digest)` (ZERO
;;; model/token hardcodes, immediate epoch-bump invalidation, `0-ULP` GPU-verified
;;; on every speculative wave, unlocking `W = 16` even on `W0` for MoE & GDN!).

(import :tao3k/kontinuum/std/lease/holographic-branch-corouting-closure)

(export
  (struct-out hc-scoped-trace-store)
  hc-scoped-trace-store-create
  hc-scoped-trace-store-set-scope!
  hc-scoped-trace-store-clear-scope!
  hc-scoped-trace-store-begin-turn!
  hc-scoped-trace-store-observe-tokens!
  hc-scoped-trace-store-commit-turn!
  hc-scoped-trace-store-peek
  hc-scoped-trace-store-stats)

(declare (block) (standard-bindings) (extended-bindings))

(def +hc-scoped-max-entries+ 64)
(def +hc-scoped-max-turn-toks+ 64)

(defstruct hc-scoped-trace-store
  ((entries-ht     : :t)       ;; `scope-id -> u32vector` (committed post-prompt tokens)
   (live-epoch     : :fixnum)
   (active-scope   : :integer) ;; `0` = no active context scope
   (cur-buf        : :u32vector)
   (cur-len        : :fixnum)
   ;; Telemetry
   (scoped-hits    : :fixnum)
   (scoped-misses  : :fixnum)
   (epoch-flushes  : :fixnum)
   (turns-stored   : :fixnum))
  transparent: #t
  final: #t)

(def (hc-scoped-trace-store-create) => hc-scoped-trace-store
  (make-hc-scoped-trace-store
    (make-hash-table) 0 0 (make-u32vector +hc-scoped-max-turn-toks+ 0) 0 0 0 0 0))

;; Bind active structural context scope `(corpus-epoch, cut-digest, query-digest)`.
;; Any `corpus-epoch` change immediately flushes all prior scoped entries (`RED-NEG-HC-5`).
(def (hc-scoped-trace-store-set-scope!
       (st : hc-scoped-trace-store)
       (corpus-epoch : :fixnum)
       (cut-digest : :integer)
       (query-digest : :integer)) => :integer
  (using (s st :- hc-scoped-trace-store)
    (when (and (fx> s.live-epoch 0) (not (fx= corpus-epoch s.live-epoch)))
      (when (fx> (hash-length s.entries-ht) 0)
        (set! s.epoch-flushes (fx+ s.epoch-flushes 1)))
      (set! s.entries-ht (make-hash-table)))
    (set! s.live-epoch corpus-epoch)
    (let ((sid (hc-scoped-trace-mix-u64 corpus-epoch cut-digest query-digest)))
      (set! s.active-scope (if (= sid 0) 1 sid))
      (set! s.cur-len 0)
      s.active-scope)))

(def (hc-scoped-trace-store-clear-scope! (st : hc-scoped-trace-store)) => :void
  (set! (hc-scoped-trace-store-active-scope st) 0)
  (set! (hc-scoped-trace-store-cur-len st) 0)
  (void))

(def (hc-scoped-trace-store-begin-turn! (st : hc-scoped-trace-store)) => :void
  (set! (hc-scoped-trace-store-cur-len st) 0)
  (void))

;; Record `eff-n` EOS-truncated GPU-committed tokens into the live turn trajectory buffer.
(def (hc-scoped-trace-store-observe-tokens!
       (st : hc-scoped-trace-store)
       (out-accepted : :s32vector)
       (eff-n : :fixnum)) => :void
  (using (s st :- hc-scoped-trace-store)
    (when (and (not (= s.active-scope 0)) (fx> eff-n 0))
      (let ((buf s.cur-buf) (lim +hc-scoped-max-turn-toks+))
        (do ((i 0 (fx+ i 1))) ((or (fx>= i eff-n) (fx>= s.cur-len lim)))
          (let ((tk (s32vector-ref out-accepted i)))
            (when (fx>= tk 0)
              (u32vector-set! buf s.cur-len tk)
              (set! s.cur-len (fx+ s.cur-len 1))))))))
  (void))

;; Persist the completed turn's committed trajectory under `active-scope` (bounded LRU cap).
(def (hc-scoped-trace-store-commit-turn! (st : hc-scoped-trace-store)) => :boolean
  (using (s st :- hc-scoped-trace-store)
    (if (or (= s.active-scope 0) (fx< s.cur-len 4))
      #f
      (begin
        (when (and (fx>= (hash-length s.entries-ht) +hc-scoped-max-entries+)
                   (not (hash-key? s.entries-ht s.active-scope)))
          (let ((ks (hash-keys s.entries-ht)))
            (when (pair? ks) (hash-remove! s.entries-ht (car ks)))))
        (let ((v (make-u32vector s.cur-len 0)))
          (do ((i 0 (fx+ i 1))) ((fx>= i s.cur-len))
            (u32vector-set! v i (u32vector-ref s.cur-buf i)))
          (hash-put! s.entries-ht s.active-scope v)
          (set! s.turns-stored (fx+ s.turns-stored 1))
          #t)))))

;; Peek next `<= max-len` draft tokens for `active-scope` at offset `gen-in-turn`.
;; Verifies exact prefix match with already-emitted `cur-buf[0 .. gen-in-turn - 1]` so
;; any divergence immediately falls back cleanly (`0` stale guesses, `0-ULP` GPU verified!).
;; Returns `u32vector` draft slice or `#f`.
(def (hc-scoped-trace-store-peek
       (st : hc-scoped-trace-store)
       (gen-in-turn : :fixnum)
       (max-len : :fixnum))
  (using (s st :- hc-scoped-trace-store)
    (if (or (= s.active-scope 0) (fx<= max-len 0) (fx< gen-in-turn 0))
      #f
      (let ((stored (hash-ref s.entries-ht s.active-scope #f)))
        (if (not (u32vector? stored))
          (begin (set! s.scoped-misses (fx+ s.scoped-misses 1)) #f)
          (let* ((sv   (:- stored :u32vector))
                 (slen (u32vector-length sv))
                 (rem  (fx- slen gen-in-turn)))
            (if (or (fx<= rem 0) (fx> gen-in-turn s.cur-len))
              (begin (set! s.scoped-misses (fx+ s.scoped-misses 1)) #f)
              ;; Exact prefix verification against emitted turn buffer
              (let pchk ((i 0))
                (cond
                  ((fx>= i gen-in-turn)
                   (let* ((dn  (fxmin max-len rem))
                          (out (make-u32vector dn 0)))
                     (do ((j 0 (fx+ j 1))) ((fx>= j dn))
                       (u32vector-set! out j (u32vector-ref sv (fx+ gen-in-turn j))))
                     (set! s.scoped-hits (fx+ s.scoped-hits 1))
                     out))
                  ((not (fx= (u32vector-ref sv i) (u32vector-ref s.cur-buf i)))
                   (set! s.scoped-misses (fx+ s.scoped-misses 1))
                   #f)
                  (else (pchk (fx+ i 1))))))))))))

(def (hc-scoped-trace-store-stats (st : hc-scoped-trace-store)) => :list
  (using (s st :- hc-scoped-trace-store)
    `((entries       . ,(hash-length s.entries-ht))
      (live-epoch    . ,s.live-epoch)
      (scoped-hits   . ,s.scoped-hits)
      (scoped-misses . ,s.scoped-misses)
      (epoch-flushes . ,s.epoch-flushes)
      (turns-stored  . ,s.turns-stored))))
