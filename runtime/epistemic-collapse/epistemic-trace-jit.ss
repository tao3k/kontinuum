;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Non-Prefix Relocatable Epistemic Trace JIT & Privacy-Preserving `< 256 B`
;;; Byzantine Gossip Macro-Draft Cartridge Codec
;;; (`runtime/epistemic-collapse/epistemic-trace-jit.ss`).
;;;
;;; Architectural Guarantees:
;;;   1. Position-Independent Local Anchor Fingerprinting: hashes only the local
;;;      sliding token anchor `[t-W .. t-1]` (63-bit FNV-1a), surviving context
;;;      compaction, mid-file edits, and cross-session jumps where prefix caches
;;;      drop to `0%` hit rate.
;;;   2. Zero-Precision-Loss Speculative Macro-Draft Cartridges: compiled spans
;;;      (`4..48` tokens) are proposed ONLY as speculative draft branches for the
;;;      target model's single-wave verifier — NEVER spliced directly into KV state.
;;;      Supports both default `strict-bit-zero-ulp` and opt-in
;;;      `canonical-quotient-zero-ulp` via `canonical-quotient-verifier.ss`.
;;;   3. Fail-Closed `< 256 B` Byzantine Gossip Wire Format: broadcasts only the
;;;      opaque anchor hash + verified macro token IDs + k-anonymity count +
;;;      model fingerprint + FNV-64 integrity seal (`<= 228 B` at max 48 tokens),
;;;      leaking ZERO raw prompt text and rejecting tampered, cross-model,
;;;      oversized, or under-anonymized frames fail-closed.
;;;
;;; Pure Gerbil Scheme + native POO, ZERO C/FFI, ZERO `Any`, ZERO raw locks.

(import (only-in :clan/poo/object .def .@)
        (only-in :tao3k/kontinuum/kernel/tile-schedule/ordered-egraph-cps-mimo
                 KernelHardwareEnvelope.)
        :tao3k/kontinuum/runtime/epistemic-collapse/canonical-quotient-verifier)

(export
  (struct-out trace-cartridge)
  (struct-out epistemic-trace-jit)
  trace-jit-anchor-hash
  create-epistemic-trace-jit
  trace-jit-record-verified-span!
  trace-jit-propose-macro-draft
  trace-jit-verify-macro-wave!
  trace-jit-encode-gossip-frame
  trace-jit-decode-gossip-frame
  trace-jit-gossip-frame-window
  trace-jit-gossip-frame-canonical?
  trace-jit-admit-gossip-frame!
  trace-jit-stats
  EpistemicTraceJit.)

;; ── Deterministic 63-Bit FNV-1a & Binary Wire Cursor Helpers ────────────────

(def +jit-fnv-offset+  1469598103934665603)
(def +jit-fnv-prime+   1099511628211)
(def +jit-wire-magic+  #x544A544B) ;; "KTJT"
(def +jit-wire-ver+    1)
(def +jit-min-macro+   4)
(def +jit-max-macro+   48)
(def +jit-default-window+ 6)
(def +jit-anonymous-session-key+ '%anonymous-session)

(def (%fnv63-step (h : :integer) (v : :integer)) => :integer
  (bitwise-and (* (bitwise-xor h (bitwise-and v #xFFFFFFFF)) +jit-fnv-prime+)
               #x7FFFFFFFFFFFFFFF))

(def (%fnv63-u8v (buf : :u8vector) (len : :fixnum)) => :integer
  (let lp ((i 0) (h +jit-fnv-offset+))
    (if (fx>= i len)
      h
      (lp (fx+ i 1)
          (bitwise-and (* (bitwise-xor h (u8vector-ref buf i)) +jit-fnv-prime+)
                       #x7FFFFFFFFFFFFFFF)))))

(def (%put-u16-le! (u8 : :u8vector) (off : :fixnum) (v : :fixnum))
  (u8vector-set! u8 off (fxand v #xFF))
  (u8vector-set! u8 (fx+ off 1) (fxand (fxarithmetic-shift-right v 8) #xFF)))

(def (%get-u16-le (u8 : :u8vector) (off : :fixnum)) => :fixnum
  (fxior (u8vector-ref u8 off)
         (fxarithmetic-shift-left (u8vector-ref u8 (fx+ off 1)) 8)))

(def (%put-u32-le! (u8 : :u8vector) (off : :fixnum) (v : :integer))
  (u8vector-set! u8 off         (bitwise-and v #xFF))
  (u8vector-set! u8 (fx+ off 1) (bitwise-and (arithmetic-shift v -8) #xFF))
  (u8vector-set! u8 (fx+ off 2) (bitwise-and (arithmetic-shift v -16) #xFF))
  (u8vector-set! u8 (fx+ off 3) (bitwise-and (arithmetic-shift v -24) #xFF)))

(def (%get-u32-le (u8 : :u8vector) (off : :fixnum)) => :integer
  (bitwise-ior
    (u8vector-ref u8 off)
    (arithmetic-shift (u8vector-ref u8 (fx+ off 1)) 8)
    (arithmetic-shift (u8vector-ref u8 (fx+ off 2)) 16)
    (arithmetic-shift (u8vector-ref u8 (fx+ off 3)) 24)))

(def (%put-u64-le! (u8 : :u8vector) (off : :fixnum) (v : :integer))
  (%put-u32-le! u8 off (bitwise-and v #xFFFFFFFF))
  (%put-u32-le! u8 (fx+ off 4) (bitwise-and (arithmetic-shift v -32) #xFFFFFFFF)))

(def (%get-u64-le (u8 : :u8vector) (off : :fixnum)) => :integer
  (bitwise-ior (%get-u32-le u8 off)
               (arithmetic-shift (%get-u32-le u8 (fx+ off 4)) 32)))

(def (%u32v-equal? (a : :u32vector) (b : :u32vector)) => :boolean
  (let ((n (u32vector-length a)))
    (and (fx= n (u32vector-length b))
         (let lp ((i 0))
           (or (fx>= i n)
               (and (= (u32vector-ref a i) (u32vector-ref b i))
                    (lp (fx+ i 1))))))))

(def (%seq->u32v seq)
  (cond
    ((u32vector? seq)
     (let* ((n (u32vector-length seq))
            (v (make-u32vector n 0)))
       (let lp ((i 0))
         (when (fx< i n)
           (u32vector-set! v i (u32vector-ref seq i))
           (lp (fx+ i 1))))
       v))
    ((vector? seq)
     (let* ((n (vector-length seq))
            (v (make-u32vector n 0)))
       (let lp ((i 0))
         (when (fx< i n)
           (u32vector-set! v i (vector-ref seq i))
           (lp (fx+ i 1))))
       v))
    ((list? seq)
     (let* ((n (length seq))
            (v (make-u32vector n 0)))
       (let lp ((i 0) (xs seq))
         (when (pair? xs)
           (u32vector-set! v i (car xs))
           (lp (fx+ i 1) (cdr xs))))
       v))
    (else (error "expected u32vector, vector, or list of token IDs" seq))))

;; ── Position-Independent Local Anchor Fingerprinter ─────────────────────────

;; Hash ONLY the trailing `window` tokens of `context-tokens`, completely
;; independent of global prefix `[0 .. len - window - 1]` or absolute position.
(def (trace-jit-anchor-hash context-tokens (window : :fixnum := 6)) => :integer
  (let* ((u32 (%seq->u32v context-tokens))
         (n   (u32vector-length u32)))
    (if (fx= n 0)
      (%fnv63-step +jit-fnv-offset+ 0)
      (let* ((w     (fxmin (fxmax 1 window) n))
             (start (fx- n w)))
        (let lp ((i start) (h (%fnv63-step +jit-fnv-offset+ w)))
          (if (fx>= i n)
            h
            (lp (fx+ i 1) (%fnv63-step h (u32vector-ref u32 i)))))))))

;; ── Relocatable Macro-Draft Cartridge & L2 Trace JIT Table ──────────────────

(defstruct trace-cartridge
  ((anchor-hash     : :integer)
   (tokens          : :u32vector)
   (k-anonymity     : :fixnum)
   (verified-hits   : :fixnum)
   (conflicts       : :fixnum)
   (last-tick       : :fixnum)
   (canonical?      : :boolean)
   (from-gossip?    : :boolean))
  final: #t
  id: tao3k/kontinuum#trace-cartridge)

(defstruct epistemic-trace-jit
  ((model-fingerprint : :integer)
   (anchor-window     : :fixnum)
   (promote-hits      : :fixnum)
   (max-entries       : :fixnum)
   (clock-tick        : :fixnum)
   (candidates        : :t)     ;; hash: anchor-hash -> trace-cartridge (staging, LRU-bounded)
   (active            : :t)     ;; hash: anchor-hash -> trace-cartridge (promoted, LRU-bounded)
   (session-sets      : :t)     ;; hash: anchor-hash -> hash-table of distinct session-ids
   (proposals         : :fixnum)
   (hits              : :fixnum)
   (misses            : :fixnum)
   (drafted-tokens    : :fixnum)
   (accepted-tokens   : :fixnum)
   (gossip-admitted   : :fixnum)
   (gossip-rejected   : :fixnum))
  final: #t
  id: tao3k/kontinuum#epistemic-trace-jit)

(def (create-epistemic-trace-jit
       model-fingerprint: (model-fingerprint : :integer := #x4B4F4E5430303031)
       anchor-window:     (anchor-window     : :fixnum  := 6)
       promote-hits:      (promote-hits      : :fixnum  := 2)
       max-entries:       (max-entries       : :fixnum  := 512))
  => epistemic-trace-jit
  (make-epistemic-trace-jit
    model-fingerprint
    (fxmax 2 (fxmin 16 anchor-window))
    (fxmax 1 promote-hits)
    (fxmax 8 max-entries)
    0
    (make-hash-table)
    (make-hash-table)
    (make-hash-table)
    0 0 0 0 0 0 0))

(def (%evict-lru-table-if-full! (tbl : :t) (cap : :fixnum) (sess-tbl : :t))
  (when (fx>= (hash-length tbl) cap)
    (let ((oldest-k #f)
          (oldest-t 0))
      (hash-for-each
        (lambda (k c)
          (let ((tk (trace-cartridge-last-tick c)))
            (when (or (not oldest-k) (fx< tk oldest-t))
              (set! oldest-t tk)
              (set! oldest-k k))))
        tbl)
      (when oldest-k
        (hash-remove! tbl oldest-k)
        (hash-remove! sess-tbl oldest-k)))))

(def (%evict-lru-if-full! (jit : epistemic-trace-jit))
  (%evict-lru-table-if-full!
    (epistemic-trace-jit-active jit)
    (epistemic-trace-jit-max-entries jit)
    (epistemic-trace-jit-session-sets jit)))

(def (%evict-candidates-if-full! (jit : epistemic-trace-jit))
  (%evict-lru-table-if-full!
    (epistemic-trace-jit-candidates jit)
    (epistemic-trace-jit-max-entries jit)
    (epistemic-trace-jit-session-sets jit)))

;; Record a distinct session observation for `ah`. Returns `#t` iff `k-anonymity`
;; should increment. Unattributed callers (`session-id = #f`) collapse into one
;; canonical anonymous bucket (`k-anonymity <= 1 < min-k`), preventing single-tenant
;; `k-anonymity` inflation into cross-node gossip.
(def (%record-session-k-anon! (jit : epistemic-trace-jit) (ah : :integer) session-id) => :boolean
  (let* ((eff-sid (or session-id +jit-anonymous-session-key+))
         (ssets   (epistemic-trace-jit-session-sets jit))
         (smap    (or (hash-get ssets ah)
                      (let ((ht (make-hash-table)))
                        (hash-put! ssets ah ht)
                        ht))))
    (if (hash-key? smap eff-sid)
      #f
      (begin
        (hash-put! smap eff-sid #t)
        #t))))

;; Record a verified deterministic token span following `anchor-context`.
;; Promotes into the active relocatable L2 cartridge table once confirmed across
;; `promote-hits` independent observations. Passing `session-id:` enforces
;; cross-session distinct `k-anonymity` accounting (Lean Theorem 50).
(def (trace-jit-record-verified-span!
       (jit : epistemic-trace-jit)
       anchor-context
       verified-span
       canonical?: (canonical? : :boolean := #f)
       session-id: (session-id #f))
  => :symbol
  (let* ((span-u32 (%seq->u32v verified-span))
         (slen     (u32vector-length span-u32)))
    (cond
      ((or (fx< slen +jit-min-macro+) (fx> slen +jit-max-macro+))
       'ignored-span-length)
      (else
       (let* ((ah   (trace-jit-anchor-hash anchor-context (epistemic-trace-jit-anchor-window jit)))
              (tick (fx+ (epistemic-trace-jit-clock-tick jit) 1))
              (act  (epistemic-trace-jit-active jit))
              (cand (epistemic-trace-jit-candidates jit)))
         (epistemic-trace-jit-clock-tick-set! jit tick)
         (let ((existing (hash-get act ah)))
           (cond
             (existing
              (if (%u32v-equal? (trace-cartridge-tokens existing) span-u32)
                (begin
                  (trace-cartridge-verified-hits-set! existing
                    (fx+ (trace-cartridge-verified-hits existing) 1))
                  (when (%record-session-k-anon! jit ah session-id)
                    (trace-cartridge-k-anonymity-set! existing
                      (fx+ (trace-cartridge-k-anonymity existing) 1)))
                  (trace-cartridge-last-tick-set! existing tick)
                  'confirmed-active)
                (let ((c (fx+ (trace-cartridge-conflicts existing) 1)))
                  (trace-cartridge-conflicts-set! existing c)
                  (when (fx>= c 2)
                    (hash-remove! act ah)
                    (hash-remove! (epistemic-trace-jit-session-sets jit) ah))
                  'conflict-demoted)))
             (else
              (let ((c-entry (hash-get cand ah)))
                (if (and c-entry (%u32v-equal? (trace-cartridge-tokens c-entry) span-u32))
                  (let ((hits (fx+ (trace-cartridge-verified-hits c-entry) 1)))
                    (trace-cartridge-verified-hits-set! c-entry hits)
                    (when (%record-session-k-anon! jit ah session-id)
                      (trace-cartridge-k-anonymity-set! c-entry
                        (fx+ (trace-cartridge-k-anonymity c-entry) 1)))
                    (trace-cartridge-last-tick-set! c-entry tick)
                    (if (fx>= hits (epistemic-trace-jit-promote-hits jit))
                      (begin
                        (%evict-lru-if-full! jit)
                        (hash-remove! cand ah)
                        (hash-put! act ah c-entry)
                        'promoted)
                      'staged-incremented))
                  (begin
                    (hash-remove! (epistemic-trace-jit-session-sets jit) ah)
                    (%record-session-k-anon! jit ah session-id)
                    (let ((fresh (make-trace-cartridge ah span-u32 1 1 0 tick canonical? #f)))
                      (if (fx<= (epistemic-trace-jit-promote-hits jit) 1)
                        (begin
                          (%evict-lru-if-full! jit)
                          (hash-put! act ah fresh)
                          'promoted)
                        (begin
                          (unless c-entry (%evict-candidates-if-full! jit))
                          (hash-put! cand ah fresh)
                          'staged-new))))))))))))))

;; Propose a relocatable macro-draft cartridge at arbitrary context position.
;; Returns a `u32vector` of up to `max-len` draft tokens on hit, or `#f` on miss.
(def (trace-jit-propose-macro-draft
       (jit : epistemic-trace-jit)
       anchor-context
       max-len: (max-len : :fixnum := 48))
  (let* ((ah   (trace-jit-anchor-hash anchor-context (epistemic-trace-jit-anchor-window jit)))
         (tick (fx+ (epistemic-trace-jit-clock-tick jit) 1))
         (c    (hash-get (epistemic-trace-jit-active jit) ah)))
    (epistemic-trace-jit-clock-tick-set! jit tick)
    (epistemic-trace-jit-proposals-set! jit (fx+ (epistemic-trace-jit-proposals jit) 1))
    (if (not c)
      (begin
        (epistemic-trace-jit-misses-set! jit (fx+ (epistemic-trace-jit-misses jit) 1))
        #f)
      (let* ((toks (trace-cartridge-tokens c))
             (n    (fxmin (u32vector-length toks) (fxmax 1 max-len)))
             (out  (make-u32vector n 0)))
        (trace-cartridge-last-tick-set! c tick)
        (epistemic-trace-jit-hits-set! jit (fx+ (epistemic-trace-jit-hits jit) 1))
        (epistemic-trace-jit-drafted-tokens-set! jit
          (fx+ (epistemic-trace-jit-drafted-tokens jit) n))
        (let lp ((i 0))
          (when (fx< i n)
            (u32vector-set! out i (u32vector-ref toks i))
            (lp (fx+ i 1))))
        out))))

;; Verify a proposed macro-draft against target greedy tokens in a single wave.
;; Under `#f` or strict `quotient-session`: exact `0-ULP` token match.
;; Under active `canonical-quotient-session`: projects draft onto idempotent
;; sub-alphabet `V_N` and admits strictly via `quotient-admit-token-match!` so
;; KV state and transcript stay identical with exact FNV-1a canonical digest.
;; Returns `(values accepted-draft-count committed-u32v canonical-digest)`.
(def (%u32v->s32v (v : :u32vector)) => :s32vector
  (let* ((n (u32vector-length v))
         (s (make-s32vector n 0)))
    (let lp ((i 0))
      (when (fx< i n)
        (s32vector-set! s i (u32vector-ref v i))
        (lp (fx+ i 1))))
    s))

(def (trace-jit-verify-macro-wave!
       (jit : epistemic-trace-jit)
       draft-tokens
       target-tokens
       quotient-session: (q-sess #f))
  (let* ((d-u32 (%seq->u32v draft-tokens))
         (t-u32 (%seq->u32v target-tokens))
         (dn    (u32vector-length d-u32))
         (tn    (u32vector-length t-u32))
         (q-on? (and q-sess (quotient-session-active? q-sess))))
    ;; Project draft onto idempotent canonical sub-alphabet `V_N = {v : N(v) == v}`
    (when q-on?
      (let plp ((i 0))
        (when (fx< i dn)
          (u32vector-set! d-u32 i (quotient-normalize-token q-sess (u32vector-ref d-u32 i)))
          (plp (fx+ i 1)))))
    (let lp ((i 0) (acc '()))
      (cond
        ((or (fx>= i dn) (fx>= i tn))
         ;; All draft tokens matched + optional bonus target token if available
         (let* ((bonus-list (if (fx< i tn)
                              (let ((bt (u32vector-ref t-u32 i)))
                                (cons (if q-on? (quotient-normalize-token q-sess bt) bt) acc))
                              acc))
                (committed (%seq->u32v (reverse bonus-list))))
           (epistemic-trace-jit-accepted-tokens-set! jit
             (fx+ (epistemic-trace-jit-accepted-tokens jit) i))
           (when q-on?
             (let ((s32 (%u32v->s32v committed)))
               (quotient-session-observe-tokens! q-sess s32 (s32vector-length s32))))
           (let ((dig (let dlp ((j 0) (h +jit-fnv-offset+))
                        (if (fx>= j (u32vector-length committed))
                          h
                          (dlp (fx+ j 1) (%fnv63-step h (u32vector-ref committed j)))))))
             (values i committed dig))))
        (else
         (let* ((yd (u32vector-ref d-u32 i))
                (yt (u32vector-ref t-u32 i))
                (ok? (if q-on?
                       (quotient-admit-token-match! q-sess yd yt)
                       (= yd yt))))
           (if ok?
             (lp (fx+ i 1) (cons yd acc))
             ;; First mismatch emits target token (normalized if quotient mode active) and terminates wave
             (let* ((corr (if q-on? (quotient-normalize-token q-sess yt) yt))
                    (committed (%seq->u32v (reverse (cons corr acc)))))
               (epistemic-trace-jit-accepted-tokens-set! jit
                 (fx+ (epistemic-trace-jit-accepted-tokens jit) i))
               (when q-on?
                 (let ((s32 (%u32v->s32v committed)))
                   (quotient-session-observe-tokens! q-sess s32 (s32vector-length s32))))
               (let ((dig (let dlp ((j 0) (h +jit-fnv-offset+))
                            (if (fx>= j (u32vector-length committed))
                              h
                              (dlp (fx+ j 1) (%fnv63-step h (u32vector-ref committed j)))))))
                 (values i committed dig))))))))))

;; ── Privacy-Preserving `< 256 B` Byzantine Gossip Wire Codec ────────────────

;; Wire layout (`28 + 4*len + 8 <= 228 B < 256 B` at max `len = 48`):
;;   [0..3]   u32 magic ("KTJT")
;;   [4..5]   u16 version (1)
;;   [6..7]   u16 flags (bit0 = canonical?)
;;   [8..15]  u64 model-fingerprint
;;   [16..23] u64 anchor-hash (opaque local fingerprint; ZERO raw context leaked!)
;;   [24..25] u16 macro-len (4..48)
;;   [26..27] u16 k-anonymity
;;   [28 .. 28+4*len-1] macro tokens (`len` x `u32`)
;;   [end-8 .. end-1]   u64 FNV-63 integrity seal over `[0 .. end-8)`
(def (trace-jit-encode-gossip-frame
       (model-fingerprint : :integer)
       (cartridge : trace-cartridge)
       anchor-window: (anchor-window : :fixnum := +jit-default-window+))
  => :u8vector
  (when (or (fx<= anchor-window 0) (fx> anchor-window 255))
    (error "trace cartridge violates gossip anchor window envelope" anchor-window))
  (let* ((toks      (trace-cartridge-tokens cartridge))
         (n         (u32vector-length toks))
         (max-bytes (.@ KernelHardwareEnvelope. max-trace-cartridge-bytes))
         (total     (fx+ 36 (fx* n 4)))
         (w-bits    (fxarithmetic-shift-left (fxand anchor-window #xFF) 8))
         (flags     (fxior (if (trace-cartridge-canonical? cartridge) 1 0) w-bits)))
    (when (or (fx< n +jit-min-macro+) (fx> n +jit-max-macro+) (fx> total max-bytes))
      (error "trace cartridge violates gossip wire size envelope" n total max-bytes))
    (let ((buf (make-u8vector total 0)))
      (%put-u32-le! buf 0  +jit-wire-magic+)
      (%put-u16-le! buf 4  +jit-wire-ver+)
      (%put-u16-le! buf 6  flags)
      (%put-u64-le! buf 8  model-fingerprint)
      (%put-u64-le! buf 16 (trace-cartridge-anchor-hash cartridge))
      (%put-u16-le! buf 24 n)
      (%put-u16-le! buf 26 (fxmax 0 (fxmin 65535 (trace-cartridge-k-anonymity cartridge))))
      (let lp ((i 0))
        (when (fx< i n)
          (%put-u32-le! buf (fx+ 28 (fx* i 4)) (u32vector-ref toks i))
          (lp (fx+ i 1))))
      (%put-u64-le! buf (fx- total 8) (%fnv63-u8v buf (fx- total 8)))
      buf)))

;; Read the exact FNV-63-sealed anchor window from a gossip frame (`0` if truncated or unset).
(def (trace-jit-gossip-frame-window (buf : :u8vector)) => :fixnum
  (if (fx< (u8vector-length buf) 8)
    0
    (fxarithmetic-shift-right (%get-u16-le buf 6) 8)))

;; Read the FNV-63-sealed `canonical?` mode bit (`flags bit0`) from a gossip frame.
(def (trace-jit-gossip-frame-canonical? (buf : :u8vector)) => :boolean
  (and (fx>= (u8vector-length buf) 8)
       (not (fx= (fxand (%get-u16-le buf 6) 1) 0))))

;; Fail-closed decoder: returns `(values ok? reason model-fp cartridge-or-#f)`.
(def (trace-jit-decode-gossip-frame (buf : :u8vector))
  (let* ((len       (u8vector-length buf))
         (max-bytes (.@ KernelHardwareEnvelope. max-trace-cartridge-bytes)))
    (cond
      ((or (fx< len (fx+ 36 (fx* +jit-min-macro+ 4))) (fx> len max-bytes))
       (values #f 'invalid-frame-size 0 #f))
      ((not (= (%get-u32-le buf 0) +jit-wire-magic+))
       (values #f 'bad-magic 0 #f))
      ((not (fx= (%get-u16-le buf 4) +jit-wire-ver+))
       (values #f 'bad-version 0 #f))
      (else
       (let* ((flags    (%get-u16-le buf 6))
              (w        (fxarithmetic-shift-right flags 8))
              (mfp      (%get-u64-le buf 8))
              (ah       (%get-u64-le buf 16))
              (n        (%get-u16-le buf 24))
              (k-anon   (%get-u16-le buf 26))
              (expected (fx+ 36 (fx* n 4))))
         (cond
           ((fx= w 0)
            (values #f 'missing-anchor-window mfp #f))
           ((or (fx< n +jit-min-macro+) (fx> n +jit-max-macro+) (not (fx= len expected)))
            (values #f 'invalid-macro-length mfp #f))
           ((not (= (%get-u64-le buf (fx- len 8)) (%fnv63-u8v buf (fx- len 8))))
            (values #f 'seal-integrity-mismatch mfp #f))
           (else
            (let ((toks (make-u32vector n 0)))
              (let lp ((i 0))
                (when (fx< i n)
                  (u32vector-set! toks i (%get-u32-le buf (fx+ 28 (fx* i 4))))
                  (lp (fx+ i 1))))
              (values #t 'ok mfp
                      (make-trace-cartridge
                        ah toks k-anon k-anon 0 0
                        (not (fx= (fxand flags 1) 0)) #t))))))))))

;; Admit a decoded gossip cartridge frame into a peer node's local Trace JIT.
;; Fail-closed on bad seal, wrong model fingerprint, k-anonymity < min-k,
;; cross-mode contamination (`[RED-NEG 47]`), or non-idempotent canonical tokens (`[RED-NEG 46]`).
(def (trace-jit-admit-gossip-frame! (jit : epistemic-trace-jit) (frame : :u8vector)
                                    require-canonical?: (require-canonical? 'any)
                                    quotient-opt:       (quotient-opt #f))
  (let ((min-k (.@ KernelHardwareEnvelope. min-k-anonymity)))
    (let-values (((ok? reason mfp cart) (trace-jit-decode-gossip-frame frame)))
      (cond
        ((not ok?)
         (epistemic-trace-jit-gossip-rejected-set! jit
           (fx+ (epistemic-trace-jit-gossip-rejected jit) 1))
         (values #f reason))
        ((not (= mfp (epistemic-trace-jit-model-fingerprint jit)))
         (epistemic-trace-jit-gossip-rejected-set! jit
           (fx+ (epistemic-trace-jit-gossip-rejected jit) 1))
         (values #f 'model-fingerprint-mismatch))
        ((fx< (trace-cartridge-k-anonymity cart) min-k)
         (epistemic-trace-jit-gossip-rejected-set! jit
           (fx+ (epistemic-trace-jit-gossip-rejected jit) 1))
         (values #f 'insufficient-k-anonymity))
        ((and (boolean? require-canonical?)
              (not (eq? (trace-cartridge-canonical? cart) require-canonical?)))
         (epistemic-trace-jit-gossip-rejected-set! jit
           (fx+ (epistemic-trace-jit-gossip-rejected jit) 1))
         (values #f 'quotient-mode-mismatch))
        ((and (trace-cartridge-canonical? cart)
              (canonical-quotient-session? quotient-opt)
              (quotient-session-active? (:- quotient-opt canonical-quotient-session))
              (let* ((qs   (:- quotient-opt canonical-quotient-session))
                     (toks (trace-cartridge-tokens cart))
                     (n    (u32vector-length toks)))
                (let lp ((i 0))
                  (and (fx< i n)
                       (or (not (quotient-token-idempotent? qs (u32vector-ref toks i)))
                           (lp (fx+ i 1)))))))
         (epistemic-trace-jit-gossip-rejected-set! jit
           (fx+ (epistemic-trace-jit-gossip-rejected jit) 1))
         (values #f 'non-idempotent-canonical-frame))
        (else
         (let* ((act      (epistemic-trace-jit-active jit))
                (cand     (epistemic-trace-jit-candidates jit))
                (ah       (trace-cartridge-anchor-hash cart))
                (existing (hash-get act ah))
                (frame-w  (trace-jit-gossip-frame-window frame)))
           (cond
             ((and existing
                   (not (trace-cartridge-from-gossip? existing))
                   (not (%u32v-equal? (trace-cartridge-tokens existing)
                                      (trace-cartridge-tokens cart))))
              (epistemic-trace-jit-gossip-rejected-set! jit
                (fx+ (epistemic-trace-jit-gossip-rejected jit) 1))
              (values #f 'local-verified-conflict))
             ((not (fx= frame-w (epistemic-trace-jit-anchor-window jit)))
              (epistemic-trace-jit-gossip-rejected-set! jit
                (fx+ (epistemic-trace-jit-gossip-rejected jit) 1))
              (values #f 'anchor-window-mismatch))
             ;; Preserve local verified authority (`from-gossip? = #f`): never downgrade
             ;; a locally verified cartridge to gossip-origin on matching tokens, blocking
             ;; two-step Byzantine overwrite attacks.
             ((and existing (not (trace-cartridge-from-gossip? existing)))
              (let ((tick (fx+ (epistemic-trace-jit-clock-tick jit) 1)))
                (epistemic-trace-jit-clock-tick-set! jit tick)
                (trace-cartridge-last-tick-set! existing tick)
                (trace-cartridge-k-anonymity-set! existing
                  (fxmax (trace-cartridge-k-anonymity existing)
                         (trace-cartridge-k-anonymity cart)))
                (epistemic-trace-jit-gossip-admitted-set! jit
                  (fx+ (epistemic-trace-jit-gossip-admitted jit) 1))
                (values #t 'admitted)))
             (else
              (let ((tick (fx+ (epistemic-trace-jit-clock-tick jit) 1)))
                (epistemic-trace-jit-clock-tick-set! jit tick)
                (trace-cartridge-last-tick-set! cart tick)
                (hash-remove! cand ah)
                (unless existing (%evict-lru-if-full! jit))
                (hash-put! act ah cart)
                (epistemic-trace-jit-gossip-admitted-set! jit
                  (fx+ (epistemic-trace-jit-gossip-admitted jit) 1))
                (values #t 'admitted))))))))))

(def (trace-jit-stats (jit : epistemic-trace-jit))
  (let* ((props (epistemic-trace-jit-proposals jit))
         (hits  (epistemic-trace-jit-hits jit))
         (acc   (epistemic-trace-jit-accepted-tokens jit)))
    (hash
      (active-cartridges (hash-length (epistemic-trace-jit-active jit)))
      (staged-candidates (hash-length (epistemic-trace-jit-candidates jit)))
      (proposals props)
      (hits hits)
      (misses (epistemic-trace-jit-misses jit))
      (hit-rate (if (fx> props 0) (/ (exact->inexact hits) (exact->inexact props)) 0.0))
      (drafted-tokens (epistemic-trace-jit-drafted-tokens jit))
      (accepted-tokens acc)
      (mean-accepted-per-hit (if (fx> hits 0) (/ (exact->inexact acc) (exact->inexact hits)) 0.0))
      (gossip-admitted (epistemic-trace-jit-gossip-admitted jit))
      (gossip-rejected (epistemic-trace-jit-gossip-rejected jit)))))

(.def EpistemicTraceJit.
  identity:               'runtime/epistemic-collapse/epistemic-trace-jit
  hardware-envelope:      KernelHardwareEnvelope.
  anchor-hash:            trace-jit-anchor-hash
  create:                 create-epistemic-trace-jit
  record-verified-span!:  trace-jit-record-verified-span!
  propose-macro-draft:    trace-jit-propose-macro-draft
  verify-macro-wave!:     trace-jit-verify-macro-wave!
  encode-gossip-frame:    trace-jit-encode-gossip-frame
  decode-gossip-frame:    trace-jit-decode-gossip-frame
  admit-gossip-frame!:    trace-jit-admit-gossip-frame!
  stats:                  trace-jit-stats)
