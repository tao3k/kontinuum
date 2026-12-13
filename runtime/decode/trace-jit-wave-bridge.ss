;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live GPU Decode Wave Bridge for Non-Prefix Relocatable `EpistemicTraceJit.`
;;; (`runtime/decode/trace-jit-wave-bridge.ss`).
;;;
;;; Connects Dimension 4 (`runtime/decode/epistemic-trace-jit.ss`) directly into
;;; live Metal 3 GPU decode waves (`EpistemicWaveDriver.` + `EpistemicChatSession.`)
;;; with Formal Red-Blue guarantees (`LiveSessionTraceJitMimoClosure.lean`):
;;;   1. Structural `model-fingerprint` derived deterministically from `gpu-program`
;;;      metadata (zero hardcoded model names or host paths) for fail-closed cross-model
;;;      `< 256 B` Byzantine gossip isolation (`[RED-NEG 46]`).
;;;   2. Position-independent local anchor window (`W` trailing tokens) that survives
;;;      context compaction, session reset, and 0%-prefix-overlap turns while keeping
;;;      all learned L2 cartridges intact (`LeanPoo.Proof.Patch.frame`).
;;;   3. Alignment-invariant `stride = 1` harvesting of GPU-verified target spans
;;;      (`L = 4..48` tokens) with distinct per-session `k-anonymity` accounting.
;;;   4. Linear macro-draft chain staging (`parent[0] = -1, parent[i] = i - 1`)
;;;      strictly bounded by hardware wave caps (GDN `<= 16` zero-replay `save-rec=1`,
;;;      MoE cold `<= 8` / hot `<= 16`, pure-attention dense `<= 32`) — ALWAYS
;;;      verified by the frozen target model on GPU (`0-ULP`, NEVER spliced into KV!).
;;;
;;; Strictly pure Gerbil Scheme + native POO: ZERO C/FFI, ZERO `server/` imports,
;;; ZERO `Any`, ZERO raw mutexes.

(import (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/contracts/objects
        (only-in :tao3k/kontinuum/kernel/tile-schedule/ordered-egraph-cps-mimo
                 KernelHardwareEnvelope.)
        "device-program.ss"
        "epistemic-trace-jit.ss")

(export
  +trace-jit-bridge-ring-cap+
  (struct-out trace-jit-wave-bridge)
  trace-jit-model-fingerprint-from-graph
  trace-jit-linear-wave-cap
  create-trace-jit-wave-bridge
  trace-jit-bridge-reset-context!
  trace-jit-bridge-seed-tokens!
  trace-jit-bridge-propose-chain!
  trace-jit-bridge-observe-committed!
  trace-jit-bridge-flush-tail!
  trace-jit-bridge-export-gossip-frames
  trace-jit-bridge-admit-gossip-frame!
  trace-jit-bridge-admit-gossip-batch!
  trace-jit-bridge-stats
  TraceJitWaveBridge.)

(def +trace-jit-bridge-ring-cap+ 128)
(def +bridge-fnv-offset+ 1469598103934665603)
(def +bridge-fnv-mul+    1099511628211)

(def (%fnv63-mix (h : :integer) (v : :integer)) => :integer
  (bitwise-and (* (bitwise-xor h (bitwise-and v #xFFFFFFFF)) +bridge-fnv-mul+)
               #x7FFFFFFFFFFFFFFF))

;; Deterministically derive a 63-bit structural model fingerprint from a live
;; `gpu-program` (op count, vocab size, recurrent/MoE/PLE flags, and first 24 op
;; metadata headers). Zero hardcoded model names or host paths!
(def (trace-jit-model-fingerprint-from-graph prog) => :integer
  (if (not prog)
    #x4B4F4E5430303031
    (let* ((nops (gpu-prog-op-count prog))
           (voc  (gpu-prog-vocab-size prog))
           (rec  (if (gpu-prog-has-recurrent? prog) 1 0))
           (moe  (if (gpu-program-has-moe? prog) 1 0))
           (ple  (if (gpu-prog-has-ple? prog) 1 0))
           (h0   (%fnv63-mix
                   (%fnv63-mix
                     (%fnv63-mix
                       (%fnv63-mix (%fnv63-mix +bridge-fnv-offset+ nops) voc)
                       rec)
                     moe)
                   ple))
           (lim  (fxmin 24 nops))
           (meta (make-u32vector 40 0)))
      (let lp ((i 0 :- :fixnum) (h h0 :- :integer)) => :integer
        (if (fx>= i lim)
          h
          (begin
            (gpu-prog-read-op prog i meta)
            (let lp2 ((j 0 :- :fixnum) (hj h :- :integer)) => :integer
              (if (fx>= j 8)
                (lp (fx+ i 1) hj)
                (lp2 (fx+ j 1) (%fnv63-mix hj (u32vector-ref meta j)))))))))))

;; Exact Lean-proved hardware wave-cap for a promoted linear macro-draft chain
;; (`LiveSessionTraceJitMimoClosure.lean` Theorems 10 & 11, `[RED-NEG 50]`):
;;   - MoE cold: `<= 8` (blocks Coupon-Collector blowup); MoE hot: `<= 16`
;;   - GDN recurrent linear chain (`save-rec = 1`, zero replay on full accept): `<= 16`
;;   - Pure-attention dense AMX: `<= 32`
(def (trace-jit-linear-wave-cap (has-rec? : :boolean)
                                (has-moe? : :boolean)
                                (hot? : :boolean)
                                (room : :fixnum)) => :fixnum
  (let ((hw (cond
              (has-moe? (if hot? 16 8))
              (has-rec? 16)
              (else 32))))
    (fxmax 1 (fxmin hw room))))

(defstruct trace-jit-wave-bridge
  ((jit             : epistemic-trace-jit)
   (anchor-window   : :fixnum)
   (learn-span-len  : :fixnum)
   (learn-stride    : :fixnum)
   (auto-learn?     : :boolean)
   (session-seq     : :fixnum)
   (ring            : :s32vector)
   (ring-len        : :fixnum)
   (gen-in-turn     : :fixnum)
   (last-canonical? : :boolean)
   (anchor-scratch  : :u32vector)
   (span-scratch    : :u32vector)
   ;; Live GPU wave telemetry
   (live-proposals  : :fixnum)
   (live-hits       : :fixnum)
   (live-waves-exec : :fixnum)
   (live-draft-acc  : :fixnum)
   (spans-harvested : :fixnum)
   (spans-promoted  : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#trace-jit-wave-bridge)

(def (create-trace-jit-wave-bridge
       prog-opt:          (prog-opt #f)
       model-fingerprint: (model-fingerprint #f)
       anchor-window:     (anchor-window : :fixnum := 6)
       promote-hits:      (promote-hits : :fixnum := 2)
       max-entries:       (max-entries : :fixnum := 512)
       learn-span-len:    (learn-span-len : :fixnum := 12)
       learn-stride:      (learn-stride : :fixnum := 1)
       auto-learn?:       (auto-learn? : :boolean := #t)
       jit-opt:           (jit-opt #f))
  => trace-jit-wave-bridge
  (let* ((aw   (fxmax 2 (fxmin 16 anchor-window)))
         (slen (fxmax 4 (fxmin 48 learn-span-len)))
         (strd (fxmax 1 learn-stride))
         (mfp  (cond
                 ((integer? model-fingerprint) model-fingerprint)
                 ((epistemic-trace-jit? jit-opt)
                  (epistemic-trace-jit-model-fingerprint (:- jit-opt epistemic-trace-jit)))
                 (else (trace-jit-model-fingerprint-from-graph prog-opt))))
         (jit  (if (epistemic-trace-jit? jit-opt)
                 (:- jit-opt epistemic-trace-jit)
                 (create-epistemic-trace-jit
                   model-fingerprint: mfp
                   anchor-window:     aw
                   promote-hits:      promote-hits
                   max-entries:       max-entries))))
    (make-trace-jit-wave-bridge
      jit (epistemic-trace-jit-anchor-window jit) slen strd auto-learn? 1
      (make-s32vector +trace-jit-bridge-ring-cap+ -1) 0 0 #f
      (make-u32vector (epistemic-trace-jit-anchor-window jit) 0)
      (make-u32vector slen 0)
      0 0 0 0 0 0)))

(def (%bridge-push-tok! (b : trace-jit-wave-bridge) (tok : :fixnum)) => :void
  (let ((ring b.ring)
        (len  b.ring-len))
    (if (fx< len +trace-jit-bridge-ring-cap+)
      (begin
        (s32vector-set! ring len tok)
        (set! b.ring-len (fx+ len 1)))
      (begin
        (do ((i 0 (fx+ i 1))) ((fx>= i (fx- +trace-jit-bridge-ring-cap+ 1)))
          (s32vector-set! ring i (s32vector-ref ring (fx+ i 1))))
        (s32vector-set! ring (fx- +trace-jit-bridge-ring-cap+ 1) tok))))
  (void))

(def (%bridge-ensure-tail-tok! (b : trace-jit-wave-bridge) (tok : :fixnum)) => :void
  (when (or (fx= b.ring-len 0)
            (not (fx= (s32vector-ref b.ring (fx- b.ring-len 1)) tok)))
    (%bridge-push-tok! b tok))
  (void))

;; Flush trailing tail spans (`4 <= tail-len < learn-span-len`) at turn end /
;; before context reset or gossip export so post-bonus-token wave tails never
;; drop back to `B = 1`!
(def (trace-jit-bridge-flush-tail! (bridge : trace-jit-wave-bridge)) => :fixnum
  (using (b bridge :- trace-jit-wave-bridge)
    (if (or (not b.auto-learn?) (fx< b.gen-in-turn 4))
      0
      (let* ((aw    b.anchor-window)
             (max-t (fxmin (fx- b.learn-span-len 1)
                           (fxmin b.gen-in-turn (fx- b.ring-len aw))))
             (anc   b.anchor-scratch)
             (cnt   0))
        (do ((tlen max-t (fx- tlen 1))) ((fx< tlen 4) cnt)
          (let ((a0  (fx- b.ring-len (fx+ aw tlen)))
                (s0  (fx- b.ring-len tlen))
                (spn (make-u32vector tlen 0)))
            (do ((j 0 (fx+ j 1))) ((fx>= j aw))
              (u32vector-set! anc j (fxmax 0 (s32vector-ref b.ring (fx+ a0 j)))))
            (do ((j 0 (fx+ j 1))) ((fx>= j tlen))
              (u32vector-set! spn j (fxmax 0 (s32vector-ref b.ring (fx+ s0 j)))))
            (let ((st (trace-jit-record-verified-span!
                        b.jit anc spn canonical?: b.last-canonical?
                        session-id: b.session-seq)))
              (set! b.spans-harvested (fx+ b.spans-harvested 1))
              (set! cnt (fx+ cnt 1))
              (when (eq? st 'promoted)
                (set! b.spans-promoted (fx+ b.spans-promoted 1))))))))))

;; Reset ONLY the rolling context window (e.g., on session reset / context
;; compaction / disjoint turn) and increment `session-seq` for distinct-session
;; `k-anonymity` accounting. Preserves ALL learned L2 cartridges (`Lean Thm 3`)!
(def (trace-jit-bridge-reset-context! (bridge : trace-jit-wave-bridge)) => :void
  (using (b bridge :- trace-jit-wave-bridge)
    (trace-jit-bridge-flush-tail! b)
    (set! b.ring-len 0)
    (set! b.gen-in-turn 0)
    (set! b.session-seq (fx+ b.session-seq 1)))
  (void))

;; Prime the rolling local anchor ring from prompt tokens (`s32vector`, `vector`,
;; or `list`). Never learns cartridges from unverified prompt text; only aligns
;; the trailing local anchor window so Turn 0 token 0 can immediately hit L2!
(def (trace-jit-bridge-seed-tokens! (bridge : trace-jit-wave-bridge) toks
                                    (reset-ring? : :boolean := #t)) => :fixnum
  (using (b bridge :- trace-jit-wave-bridge)
    (when reset-ring?
      (trace-jit-bridge-flush-tail! b)
      (set! b.ring-len 0)
      (set! b.gen-in-turn 0))
    (let* ((s32 (cond
                  ((s32vector? toks) toks)
                  ((u32vector? toks)
                   (let* ((n (u32vector-length toks)) (v (make-s32vector n 0)))
                     (do ((i 0 (fx+ i 1))) ((fx>= i n) v)
                       (s32vector-set! v i (u32vector-ref toks i)))))
                  ((vector? toks)
                   (let* ((n (vector-length toks)) (v (make-s32vector n 0)))
                     (do ((i 0 (fx+ i 1))) ((fx>= i n) v)
                       (s32vector-set! v i (:- (vector-ref toks i) :fixnum)))))
                  ((list? toks)
                   (let* ((n (length toks)) (v (make-s32vector n 0)))
                     (let lp ((xs toks) (i 0))
                       (if (null? xs) v
                         (begin (s32vector-set! v i (:- (car xs) :fixnum))
                                (lp (cdr xs) (fx+ i 1)))))))
                  (else '#s32())))
           (n    (s32vector-length s32))
           (keep (fxmin +trace-jit-bridge-ring-cap+ n))
           (off  (fx- n keep)))
      (do ((i 0 (fx+ i 1))) ((fx>= i keep))
        (%bridge-push-tok! b (s32vector-ref s32 (fx+ off i))))
      keep)))

;; Query the relocatable L2 Trace-JIT for the local trailing anchor ending at
;; `cur-tok` (`0%` prefix-overlap invariant, Lean Theorem 6). On hit, writes a
;; strictly valid linear verification chain `[cur-tok, d0, ..., d_{m-1}]`
;; (`parent[0] = -1, parent[i] = i - 1`) bounded by `trace-jit-linear-wave-cap`
;; (`<= 16` GDN, `<= 8/16` MoE, `<= 32` dense) into `out-toks`/`out-pars`.
;; Returns `(values v-n hit?)`.
(def (trace-jit-bridge-propose-chain! (bridge : trace-jit-wave-bridge)
                                      (cur-tok : :fixnum)
                                      (out-toks : :s32vector)
                                      (out-pars : :s32vector)
                                      (room : :fixnum)
                                      (has-rec? : :boolean)
                                      (has-moe? : :boolean)
                                      (hot? : :boolean := #f))
  (using (b bridge :- trace-jit-wave-bridge)
    (%bridge-ensure-tail-tok! b cur-tok)
    (let* ((aw      b.anchor-window)
           (cap     (fxmin (trace-jit-linear-wave-cap has-rec? has-moe? hot? room)
                           (fxmin (s32vector-length out-toks) (s32vector-length out-pars))))
           (max-len (fx- cap 1)))
      (s32vector-set! out-toks 0 cur-tok)
      (s32vector-set! out-pars 0 -1)
      (if (or (fx< b.ring-len aw) (fx<= max-len 0))
        (values 1 #f)
        (let ((start (fx- b.ring-len aw))
              (anc   b.anchor-scratch))
          (do ((i 0 (fx+ i 1))) ((fx>= i aw))
            (u32vector-set! anc i (fxmax 0 (s32vector-ref b.ring (fx+ start i)))))
          (set! b.live-proposals (fx+ b.live-proposals 1))
          (let ((draft (trace-jit-propose-macro-draft b.jit anc max-len: max-len)))
            (if (not (u32vector? draft))
              (values 1 #f)
              (let ((dn (fxmin max-len (u32vector-length draft))))
                (do ((i 0 (fx+ i 1))) ((fx>= i dn))
                  (s32vector-set! out-toks (fx+ i 1) (u32vector-ref draft i))
                  (s32vector-set! out-pars (fx+ i 1) i))
                (set! b.live-hits (fx+ b.live-hits 1))
                (values (fx+ 1 dn) #t)))))))))

;; Observe GPU-committed target-verified tokens `[out-accepted[0 .. n-acc-1]]`
;; immediately following `cur-tok`. Updates Trace-JIT accepted-token accounting
;; and harvests sliding `(anchor[W] -> verified_span[L])` cartridges from the
;; target-verified output stream with distinct per-session `k-anonymity`.
(def (trace-jit-bridge-observe-committed! (bridge : trace-jit-wave-bridge)
                                          (cur-tok : :fixnum)
                                          (out-accepted : :s32vector)
                                          (n-acc : :fixnum)
                                          (was-hit? : :boolean := #f)
                                          (canonical? : :boolean := #f)) => :void
  (using (b bridge :- trace-jit-wave-bridge)
    (when (fx> n-acc 0)
      (set! b.last-canonical? canonical?)
      (%bridge-ensure-tail-tok! b cur-tok)
      (when was-hit?
        (let ((d-acc (fxmax 0 (fx- n-acc 1))))
          (set! b.live-waves-exec (fx+ b.live-waves-exec 1))
          (set! b.live-draft-acc (fx+ b.live-draft-acc d-acc))
          (epistemic-trace-jit-accepted-tokens-set!
            b.jit (fx+ (epistemic-trace-jit-accepted-tokens b.jit) d-acc))))
      (let ((aw   b.anchor-window)
            (slen b.learn-span-len)
            (strd b.learn-stride)
            (anc  b.anchor-scratch)
            (spn  b.span-scratch))
        (do ((i 0 (fx+ i 1))) ((fx>= i n-acc))
          (let ((tk (s32vector-ref out-accepted i)))
            (%bridge-push-tok! b tk)
            (set! b.gen-in-turn (fx+ b.gen-in-turn 1))
            (when (and b.auto-learn?
                       (fx>= b.gen-in-turn slen)
                       (fx>= b.ring-len (fx+ aw slen))
                       (fx= (fxmodulo (fx- b.gen-in-turn slen) strd) 0))
              (let ((a0 (fx- b.ring-len (fx+ aw slen)))
                    (s0 (fx- b.ring-len slen)))
                (do ((j 0 (fx+ j 1))) ((fx>= j aw))
                  (u32vector-set! anc j (fxmax 0 (s32vector-ref b.ring (fx+ a0 j)))))
                (do ((j 0 (fx+ j 1))) ((fx>= j slen))
                  (u32vector-set! spn j (fxmax 0 (s32vector-ref b.ring (fx+ s0 j)))))
                (let ((st (trace-jit-record-verified-span!
                            b.jit anc spn canonical?: canonical?
                            session-id: b.session-seq)))
                  (set! b.spans-harvested (fx+ b.spans-harvested 1))
                  (when (eq? st 'promoted)
                    (set! b.spans-promoted (fx+ b.spans-promoted 1)))))))))))
  (void))

;; Export all privacy-preserving `< 256 B` FNV-63 sealed Byzantine gossip frames
;; whose `k-anonymity >= min-k` (default `KernelHardwareEnvelope. min-k-anonymity = 8`).
(def (trace-jit-bridge-export-gossip-frames
       (bridge : trace-jit-wave-bridge)
       min-k: (min-k : :fixnum := (.@ KernelHardwareEnvelope. min-k-anonymity)))
  => :list
  (using (b bridge :- trace-jit-wave-bridge)
    (trace-jit-bridge-flush-tail! b)
    (let ((mfp (epistemic-trace-jit-model-fingerprint b.jit))
          (out '()))
      (hash-for-each
        (lambda (_ah cart)
          (when (and (trace-cartridge? cart)
                     (fx>= (trace-cartridge-k-anonymity (:- cart trace-cartridge)) min-k))
            (set! out (cons (trace-jit-encode-gossip-frame mfp (:- cart trace-cartridge)) out))))
        (epistemic-trace-jit-active b.jit))
      (reverse out))))

;; Admit ONE `< 256 B` Byzantine gossip frame fail-closed (validates magic, size,
;; FNV-63 seal, exact structural `model-fingerprint`, and `k-anonymity >= 8`).
(def (trace-jit-bridge-admit-gossip-frame! (bridge : trace-jit-wave-bridge) (frame : :u8vector))
  (trace-jit-admit-gossip-frame! (trace-jit-wave-bridge-jit bridge) frame))

;; Admit a batch of `< 256 B` Byzantine gossip frames, returning `(values admitted rejected)`.
(def (trace-jit-bridge-admit-gossip-batch! (bridge : trace-jit-wave-bridge) (frames : :list))
  (let lp ((xs frames) (ok-n 0) (rej-n 0))
    (if (null? xs)
      (values ok-n rej-n)
      (let-values (((ok? _why) (trace-jit-bridge-admit-gossip-frame! bridge (:- (car xs) :u8vector))))
        (if ok?
          (lp (cdr xs) (fx+ ok-n 1) rej-n)
          (lp (cdr xs) ok-n (fx+ rej-n 1)))))))

(def (trace-jit-bridge-stats (bridge : trace-jit-wave-bridge)) => :list
  (using (b bridge :- trace-jit-wave-bridge)
    (let ((jst (trace-jit-stats b.jit)))
      `((model-fingerprint . ,(epistemic-trace-jit-model-fingerprint b.jit))
        (anchor-window     . ,b.anchor-window)
        (learn-span-len    . ,b.learn-span-len)
        (session-seq       . ,b.session-seq)
        (active-cartridges . ,(hash-ref jst 'active-cartridges 0))
        (staged-candidates . ,(hash-ref jst 'staged-candidates 0))
        (live-proposals    . ,b.live-proposals)
        (live-hits         . ,b.live-hits)
        (live-waves-exec   . ,b.live-waves-exec)
        (live-draft-acc    . ,b.live-draft-acc)
        (spans-harvested   . ,b.spans-harvested)
        (spans-promoted    . ,b.spans-promoted)
        (gossip-admitted   . ,(hash-ref jst 'gossip-admitted 0))
        (gossip-rejected   . ,(hash-ref jst 'gossip-rejected 0))))))

(.def (TraceJitWaveBridge. self [AlgorithmEngineBase.])
  feature-name:        'decode-live-gpu-trace-jit-wave-bridge
  implementation-name: 'relocatable-nonprefix-byzantine-gossip-gpu-wave-bridge
  zero-ulp-exact?:     #t
  model-fingerprint:   trace-jit-model-fingerprint-from-graph
  linear-wave-cap:     trace-jit-linear-wave-cap
  create:              create-trace-jit-wave-bridge
  reset-context!:      trace-jit-bridge-reset-context!
  seed-tokens!:        trace-jit-bridge-seed-tokens!
  propose-chain!:      trace-jit-bridge-propose-chain!
  observe-committed!:  trace-jit-bridge-observe-committed!
  export-gossip:       trace-jit-bridge-export-gossip-frames
  admit-gossip!:       trace-jit-bridge-admit-gossip-frame!
  stats:               trace-jit-bridge-stats)
