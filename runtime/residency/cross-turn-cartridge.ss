;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Cross-Turn Algebraic GDN/KV State Cartridge Manager (ADR-0120 / REQ-CART-1..6)
;;; (`runtime/decode/cross-turn-cartridge.ss`).
;;;
;;; Eliminates redundant multi-turn prompt re-prefill (`O(blast_radius)`):
;;;   1. Tracks the exact GPU-committed token sequence `live-toks[0..pos-1]`
;;;      paired with 64-bit FNV-1a Merkle prefix digests (`fnv64-tok-step`).
;;;   2. Maintains a bounded multi-slot checkpoint bank backed by
;;;      `gdn-lineage-pool` (saving Metal GDN recurrent buffers `S_t`/`conv_state`,
;;;      exact per-layer compacted OOPP `layer-emuu-kv-pos[0..63]`, and `oopp-compacted?`).
;;;   3. Enforces fail-closed SWA circular-ring anti-aliasing (`cur_kv - ckpt_kv < slack`)
;;;      so wrapped sliding-window slots are never aliased on rollback.
;;;   4. Computes ADR-0120 `select-gdn-cartridge-repr` & coupling-drift envelopes
;;;      for edited/branched suffix spans.
;;;
;;; Pure Gerbil Scheme: ZERO C/FFI, ZERO `server/` imports, ZERO `Any`, ZERO raw mutex.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        (only-in :tao3k/kontinuum/runtime/residency/gdn-cartridge-hybrid-bundle
                 select-gdn-cartridge-repr
                 evaluate-cross-layer-coupling-policy)
        :tao3k/kontinuum/runtime/decode/device-program
        :tao3k/kontinuum/runtime/decode/gdn-lineage-pool)

(export
  +cartridge-fnv64-offset+
  +cartridge-fnv64-prime+
  +cartridge-fnv64-mask+
  fnv64-tok-step
  fnv64-s32-prefix
  s32-lcp-len
  (struct-out cartridge-checkpoint)
  (struct-out cross-turn-prefill-plan)
  (struct-out cross-turn-cartridge-manager)
  create-cross-turn-cartridge-manager
  cartridge-manager-reset!
  cartridge-checkpoint-swa-intact?
  cross-turn-plan-prefill
  cross-turn-capture-checkpoint!
  cross-turn-restore-checkpoint!
  cross-turn-record-committed-span!
  cross-turn-set-live-trajectory!
  cross-turn-record-prefill-stats!
  cross-turn-cartridge-stats
  CrossTurnCartridgeManager.)

(def +cartridge-fnv64-offset+ #xCBF29CE484222325)
(def +cartridge-fnv64-prime+  #x00000100000001B3)
(def +cartridge-fnv64-mask+   #xFFFFFFFFFFFFFFFF)

(def (fnv64-tok-step (h : :integer) (tok : :fixnum)) => :integer
  (bitwise-and (* (bitwise-xor h (bitwise-and tok #xFFFFFFFF))
                  +cartridge-fnv64-prime+)
               +cartridge-fnv64-mask+))

(def (fnv64-s32-prefix (vec : :s32vector) (len : :fixnum)) => :integer
  (let ((n (fxmin len (s32vector-length vec))))
    (let lp ((i 0) (h +cartridge-fnv64-offset+))
      (if (fx>= i n)
        h
        (lp (fx+ i 1) (fnv64-tok-step h (s32vector-ref vec i)))))))

(def (s32-lcp-len (a : :s32vector) (alen : :fixnum)
                  (b : :s32vector) (blen : :fixnum)) => :fixnum
  (let ((lim (fxmin (fxmin alen (s32vector-length a))
                    (fxmin blen (s32vector-length b)))))
    (let lp ((i 0))
      (if (or (fx>= i lim)
              (not (fx= (s32vector-ref a i) (s32vector-ref b i))))
        (:- i :fixnum)
        (lp (fx+ i 1))))))

(def (%clone-u32 (src : :u32vector)) => :u32vector
  (let* ((n (u32vector-length src)) (dst (make-u32vector n 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) dst)
      (u32vector-set! dst i (u32vector-ref src i)))))

(def (%clone-s32-prefix (src : :s32vector) (len : :fixnum)) => :s32vector
  (let* ((n (fxmin len (s32vector-length src))) (dst (make-s32vector n 0)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) dst)
      (s32vector-set! dst i (s32vector-ref src i)))))

;; Scan `gpu-program` for minimum circular SWA ring slack (`kv_cap - swa_win`).
;; Returns `0` when the model has no circular SWA ring (unlimited global KV rollback).
(def (%scan-prog-swa-slack prog) => :fixnum
  (if (not prog)
    0
    (let ((nops (gpu-prog-op-count prog))
          (op   (make-u32vector 40 0))
          (min-s #x3FFFFFFF))
      (do ((i 0 (fx+ i 1))) ((fx>= i nops))
        (gpu-prog-read-op prog i op)
        (when (fx= (u32vector-ref op 0) +mg-op-gqa-attn+)
          (let ((kv-cap  (u32vector-ref op 28))
                (swa-win (u32vector-ref op 30)))
            (when (and (fx> kv-cap 0) (fx> swa-win 0))
              (set! min-s (fxmin min-s (fxmax 1 (fx- kv-cap swa-win))))))))
      (if (fx= min-s #x3FFFFFFF) 0 min-s))))

(defstruct cartridge-checkpoint
  ((id             : :fixnum)
   (slot-id        : :fixnum)     ;; `gdn-lineage-pool` slot (`-1` in pure-Scheme PBT mode)
   (epoch          : :fixnum)
   (pos            : :fixnum)     ;; exact logical token count committed into GPU state
   (next-in-tok    : :fixnum)
   (merkle-digest  : :integer)    ;; FNV-64 over `prefix-toks[0..pos-1]`
   (prefix-toks    : :s32vector)  ;; immutable snapshot of committed tokens `[0..pos)`
   (layer-emuu-kv-pos   : :u32vector)  ;; per-layer compacted KV watermarks at snapshot time
   (oopp-compacted? : :boolean)
   (repr-hint      : :symbol)     ;; ADR-0120 `'lowrank-wy` | `'dense-affine`
   (coupling-mode  : :symbol))    ;; ADR-0120 `'exact-single-layer` | `'weak-coupling-direct` | `'reanchor-required`
  transparent: #t
  final: #t)

(defstruct cross-turn-prefill-plan
  ((action        : :symbol)      ;; `'live-continue` | `'cartridge-restore` | `'cold-prefill`
   (start-pos     : :fixnum)      ;; logical token offset to resume prefill from
   (delta-tokens  : :fixnum)      ;; tokens to actually prefill (`n-pf - start-pos`)
   (reused-tokens : :fixnum)      ;; prefix tokens skipped (`start-pos`)
   (checkpoint    : :t)           ;; matching `cartridge-checkpoint` when `'cartridge-restore`, else `#f`
   (repr-hint     : :symbol))     ;; ADR-0120 operator regime for the delta span
  transparent: #t
  final: #t)

(defstruct cross-turn-cartridge-manager
  (prog
   pool                            ;; `gdn-lineage-pool` (or `#f` in pure-Scheme PBT mode)
   (slot-cap        : :fixnum)
   (swa-slack       : :fixnum)     ;; `0` = no circular SWA wraparound; `> 0` = max safe KV delta
   (live-toks       : :s32vector)  ;; growable exact GPU-committed trajectory `[0..live-len)`
   (live-len        : :fixnum)
   (live-merkle     : :integer)
   (checkpoints     : :list)       ;; MRU list of active `cartridge-checkpoint`s
   (next-ckpt-id    : :fixnum)
   (next-epoch      : :fixnum)
   ;; Telemetry
   (turns-planned   : :fixnum)
   (live-hits       : :fixnum)
   (restore-hits    : :fixnum)
   (cold-misses     : :fixnum)
   (swa-guards      : :fixnum)
   (logical-toks    : :fixnum)
   (prefilled-toks  : :fixnum)
   (reused-toks     : :fixnum))
  transparent: #t
  final: #t)

(def (create-cross-turn-cartridge-manager prog
                                          slot-cap: (slot-cap : :fixnum := 8)
                                          pool: (pool-opt #f)
                                          swa-slack-override: (swa-ov : :fixnum := -1))
  => cross-turn-cartridge-manager
  (let* ((cap   (fxmax 1 (fxmin 16 slot-cap)))
         (pool  (or pool-opt (and prog (make-gdn-lineage-pool prog cap))))
         (slack (if (fx>= swa-ov 0) swa-ov (%scan-prog-swa-slack prog))))
    (make-cross-turn-cartridge-manager
      prog pool cap slack
      (make-s32vector 1024 0) 0 +cartridge-fnv64-offset+
      '() 1 1
      0 0 0 0 0 0 0 0)))

(def (%release-all-checkpoints! (mgr : cross-turn-cartridge-manager)) => :void
  (using (m mgr :- cross-turn-cartridge-manager)
    (when m.pool
      (for-each
        (lambda (ck)
          (let ((sid (cartridge-checkpoint-slot-id ck)))
            (when (fx>= sid 0) (gdn-pool-release-slot! m.pool sid))))
        m.checkpoints))
    (set! m.checkpoints '()))
  (void))

(def (cartridge-manager-reset! (mgr : cross-turn-cartridge-manager)) => :void
  (using (m mgr :- cross-turn-cartridge-manager)
    (%release-all-checkpoints! m)
    (set! m.live-len 0)
    (set! m.live-merkle +cartridge-fnv64-offset+)
    (set! m.turns-planned 0)
    (set! m.live-hits 0)
    (set! m.restore-hits 0)
    (set! m.cold-misses 0)
    (set! m.swa-guards 0)
    (set! m.logical-toks 0)
    (set! m.prefilled-toks 0)
    (set! m.reused-toks 0))
  (void))

(def (%ensure-live-cap! (m : cross-turn-cartridge-manager) (need : :fixnum)) => :void
  (let ((cur (s32vector-length m.live-toks)))
    (when (fx> need cur)
      (let* ((nc (let lp ((c (fxmax 1024 cur))) (if (fx>= c need) c (lp (fx* c 2)))))
             (nv (make-s32vector nc 0)))
        (do ((i 0 (fx+ i 1))) ((fx>= i m.live-len))
          (s32vector-set! nv i (s32vector-ref m.live-toks i)))
        (set! m.live-toks nv))))
  (void))

;; Append newly GPU-committed tokens `toks[off .. off + n)` to `live-toks`.
(def (cross-turn-record-committed-span! (mgr : cross-turn-cartridge-manager)
                                        (toks : :s32vector)
                                        (off : :fixnum)
                                        (n : :fixnum)) => :fixnum
  (using (m mgr :- cross-turn-cartridge-manager)
    (when (fx> n 0)
      (%ensure-live-cap! m (fx+ m.live-len n))
      (let ((base m.live-len))
        (let lp ((i 0) (h m.live-merkle))
          (if (fx>= i n)
            (begin
              (set! m.live-len (fx+ base n))
              (set! m.live-merkle h))
            (let ((tk (s32vector-ref toks (fx+ off i))))
              (s32vector-set! m.live-toks (fx+ base i) tk)
              (lp (fx+ i 1) (fnv64-tok-step h tk)))))))
    m.live-len))

(def (cross-turn-set-live-trajectory! (mgr : cross-turn-cartridge-manager)
                                      (toks : :s32vector)
                                      (len : :fixnum)) => :fixnum
  (using (m mgr :- cross-turn-cartridge-manager)
    (set! m.live-len 0)
    (set! m.live-merkle +cartridge-fnv64-offset+)
    (cross-turn-record-committed-span! m toks 0 len)))

;; Fail-closed circular SWA ring anti-aliasing check: verifies that no layer's
;; circular SWA KV slots at `ckpt.layer-emuu-kv-pos[l]` were overwritten by subsequent
;; writes up to `cur-kv[l]`.
(def (cartridge-checkpoint-swa-intact? (ckpt : cartridge-checkpoint)
                                       (cur-kv : :u32vector)
                                       (swa-slack : :fixnum)) => :boolean
  (if (fx<= swa-slack 0)
    #t
    (let* ((ck-kv (cartridge-checkpoint-layer-emuu-kv-pos ckpt))
           (n     (fxmin (u32vector-length ck-kv) (u32vector-length cur-kv))))
      (let lp ((l 0))
        (if (fx>= l n)
          #t
          (let ((delta (fx- (u32vector-ref cur-kv l) (u32vector-ref ck-kv l))))
            (if (or (fx< delta 0) (fx>= delta swa-slack))
              #f
              (lp (fx+ l 1)))))))))

;; Plan optimal `O(blast_radius)` prefill for incoming prompt `pids-s32[0..n-pf)`
;; (where `n-pf = len(pids) - 1`, leaving `pids[n-pf]` as the first decode seed).
(def (cross-turn-plan-prefill (mgr : cross-turn-cartridge-manager)
                              (pids-s32 : :s32vector)
                              (n-pf : :fixnum)) => cross-turn-prefill-plan
  (using (m mgr :- cross-turn-cartridge-manager)
    (let* ((cur-pos (if m.prog (gpu-prog-pos m.prog) m.live-len))
           (cur-kv  (if m.prog (gpu-prog-layer-emuu-kv-pos m.prog) (make-u32vector 64 cur-pos)))
           (live-ok? (and (fx> m.live-len 0)
                          (fx= cur-pos m.live-len)
                          (fx<= m.live-len n-pf)
                          (fx= (s32-lcp-len m.live-toks m.live-len pids-s32 n-pf) m.live-len))))
      (if live-ok?
        (let ((del (fx- n-pf m.live-len)))
          (make-cross-turn-prefill-plan
            'live-continue m.live-len del m.live-len #f
            (select-gdn-cartridge-repr (fxmax 1 del) 128 128)))
        ;; Search retained checkpoints for the deepest exact prefix match with intact SWA ring
        (let lp ((xs m.checkpoints) (best #f) (best-pos 0) (blocked 0))
          (if (null? xs)
            (begin
              (when (fx> blocked 0) (set! m.swa-guards (fx+ m.swa-guards blocked)))
              (if best
                (let ((del (fx- n-pf best-pos)))
                  (make-cross-turn-prefill-plan
                    'cartridge-restore best-pos del best-pos best
                    (select-gdn-cartridge-repr (fxmax 1 del) 128 128)))
                (make-cross-turn-prefill-plan
                  'cold-prefill 0 n-pf 0 #f
                  (select-gdn-cartridge-repr (fxmax 1 n-pf) 128 128))))
            (let* ((ck   (car xs))
                   (cpos (cartridge-checkpoint-pos ck)))
              (if (and (fx> cpos best-pos)
                       (fx<= cpos n-pf)
                       (fx= (s32-lcp-len (cartridge-checkpoint-prefix-toks ck) cpos pids-s32 n-pf) cpos)
                       (= (fnv64-s32-prefix pids-s32 cpos) (cartridge-checkpoint-merkle-digest ck)))
                (if (cartridge-checkpoint-swa-intact? ck cur-kv m.swa-slack)
                  (lp (cdr xs) ck cpos blocked)
                  (lp (cdr xs) best best-pos (fx+ blocked 1)))
                (lp (cdr xs) best best-pos blocked)))))))))

;; Capture a multi-turn state checkpoint at current `(gpu-prog-pos, live-toks[0..pos))`.
;; Evicts the oldest checkpoint slot if the bank is at capacity (`slot-cap`).
(def (cross-turn-capture-checkpoint! (mgr : cross-turn-cartridge-manager)
                                     (next-in-tok : :fixnum := -1))
  (using (m mgr :- cross-turn-cartridge-manager)
    (let ((pos (if m.prog (gpu-prog-pos m.prog) m.live-len)))
      (if (or (fx<= pos 0) (not (fx= pos m.live-len)))
        #f
        ;; Deduplicate if an identical `(pos, merkle)` checkpoint already exists
        (let ((dup (let f ((xs m.checkpoints))
                     (cond ((null? xs) #f)
                           ((and (fx= (cartridge-checkpoint-pos (car xs)) pos)
                                 (= (cartridge-checkpoint-merkle-digest (car xs)) m.live-merkle))
                            (car xs))
                           (else (f (cdr xs)))))))
          (if dup
            dup
            (begin
              ;; Root-anchor-preserving eviction: when `slot-cap >= 3`, retain the
              ;; earliest turn-1 root anchor `(car rev)` and evict the oldest
              ;; intermediate turn `(cadr rev)` so mid-session rollback to Turn 1
              ;; stays O(1) across arbitrarily long multi-turn chats.
              (when (fx>= (length m.checkpoints) m.slot-cap)
                (let* ((rev    (reverse m.checkpoints))
                       (evict  (if (fx>= (length rev) 3) (cadr rev) (car rev)))
                       (keep   (reverse (if (fx>= (length rev) 3)
                                          (cons (car rev) (cddr rev))
                                          (cdr rev))))
                       (osid   (cartridge-checkpoint-slot-id evict)))
                  (when (and m.pool (fx>= osid 0))
                    (gdn-pool-release-slot! m.pool osid))
                  (set! m.checkpoints keep)))
              (let* ((ep   m.next-epoch)
                     (cid  m.next-ckpt-id)
                     (sid  (if m.pool (gdn-pool-alloc-and-snapshot! m.pool -1 ep next-in-tok) -1))
                     (lkv  (if m.prog
                             (let-values (((_p kv _c) (gpu-prog-snapshot-oopp-cursors m.prog))) kv)
                             (make-u32vector 64 pos)))
                     (cmp? (if m.prog (gpu-prog-oopp-compacted? m.prog) #f))
                     (nl   (if (and m.prog (gpu-prog-oopp-layer-meta m.prog))
                             (let ((v (gpu-prog-oopp-attn-lidx m.prog))) (fxmax 1 (vector-length v)))
                             1)))
                (if (and m.pool (fx< sid 0))
                  #f
                  (let-values (((_ok _code rep) (evaluate-cross-layer-coupling-policy nl 50 150)))
                    (let ((ck (make-cartridge-checkpoint
                                cid sid ep pos next-in-tok m.live-merkle
                                (%clone-s32-prefix m.live-toks pos) lkv cmp?
                                (select-gdn-cartridge-repr pos 128 128)
                                (or (and (hash-table? rep) (hash-get rep "mode")) 'exact-single-layer))))
                      (set! m.next-epoch (fx+ ep 1))
                      (set! m.next-ckpt-id (fx+ cid 1))
                      (set! m.checkpoints (cons ck m.checkpoints))
                      ck)))))))))))

;; Restore GPU recurrent buffers (`S_t`, `conv_state`, `ple`) + exact per-layer
;; OOPP KV cursors + `live-toks` from checkpoint `ckpt`. Returns `#t` on success.
(def (cross-turn-restore-checkpoint! (mgr : cross-turn-cartridge-manager)
                                     (ckpt : cartridge-checkpoint)) => :boolean
  (using (m mgr :- cross-turn-cartridge-manager)
    (let* ((cpos (cartridge-checkpoint-pos ckpt))
           (sid  (cartridge-checkpoint-slot-id ckpt))
           (ep   (cartridge-checkpoint-epoch ckpt))
           (ok?  (cond
                   ((and m.pool (fx>= sid 0))
                    (let-values (((rc _rp _re _rt) (gdn-pool-restore-slot! m.pool sid 0 ep)))
                      (fx= rc 0)))
                   (m.prog
                    (gpu-prog-restore-oopp-cursors!
                      m.prog cpos
                      (cartridge-checkpoint-layer-emuu-kv-pos ckpt)
                      (cartridge-checkpoint-oopp-compacted? ckpt))
                    #t)
                   (else #t))))
      (when ok?
        (cross-turn-set-live-trajectory! m (cartridge-checkpoint-prefix-toks ckpt) cpos))
      ok?)))

(def (cross-turn-record-prefill-stats! (mgr : cross-turn-cartridge-manager)
                                       (plan : cross-turn-prefill-plan)) => :void
  (using (m mgr :- cross-turn-cartridge-manager)
    (set! m.turns-planned (fx+ m.turns-planned 1))
    (case (cross-turn-prefill-plan-action plan)
      ((live-continue)     (set! m.live-hits (fx+ m.live-hits 1)))
      ((cartridge-restore) (set! m.restore-hits (fx+ m.restore-hits 1)))
      (else                (set! m.cold-misses (fx+ m.cold-misses 1))))
    (let ((d (cross-turn-prefill-plan-delta-tokens plan))
          (r (cross-turn-prefill-plan-reused-tokens plan)))
      (set! m.logical-toks (fx+ m.logical-toks (fx+ d r)))
      (set! m.prefilled-toks (fx+ m.prefilled-toks d))
      (set! m.reused-toks (fx+ m.reused-toks r))))
  (void))

(def (cross-turn-cartridge-stats (mgr : cross-turn-cartridge-manager)) => :list
  (using (m mgr :- cross-turn-cartridge-manager)
    `((turns-planned       . ,m.turns-planned)
      (live-continue-hits  . ,m.live-hits)
      (cartridge-restores  . ,m.restore-hits)
      (cold-prefills       . ,m.cold-misses)
      (swa-guard-blocks    . ,m.swa-guards)
      (active-checkpoints  . ,(length m.checkpoints))
      (live-committed-pos  . ,m.live-len)
      (logical-prompt-toks . ,m.logical-toks)
      (actual-prefill-toks . ,m.prefilled-toks)
      (reused-prefix-toks  . ,m.reused-toks)
      (blast-radius-ratio  . ,(fl/ (exact->inexact m.prefilled-toks)
                                   (exact->inexact (fxmax 1 m.logical-toks)))))))

(.def (CrossTurnCartridgeManager. self [AlgorithmEngineBase.])
  feature-name:        'decode-cross-turn-algebraic-state-cartridge
  implementation-name: 'zero-reprefill-merkle-gdn-oopp-cartridge-manager
  zero-ulp-exact?:     #t
  create:              create-cross-turn-cartridge-manager
  plan-prefill:        cross-turn-plan-prefill
  capture-checkpoint!: cross-turn-capture-checkpoint!
  restore-checkpoint!: cross-turn-restore-checkpoint!
  stats:               cross-turn-cartridge-stats)
