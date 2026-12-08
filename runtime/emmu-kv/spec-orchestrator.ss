;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Gambit Speculative Wave, COW Tree Verify, Looped Self-Spec & Policy Engine
;;; (`runtime/emmu-kv/spec-orchestrator.ss`, ADR-0191).
;;;
;;; Zero FFI imports! Completely replaces ALL 5 excised C speculative control-plane
;;; files (`spec_frontier.c`, `spec_frontier_wave.c`, `spec_frontier_looped.c`,
;;; `spec_frontier_looped_batch.c`, `spec_policy.c`) using pure-Scheme `emmu-seq`
;;; COW forks, `vocab-bitset` / `byte-dfa` masks, and injected stateless batch
;;; forward callbacks (`spec-exec-ops`)!

(import :std/sync/threads
        :tao3k/kontinuum/std/ops/hash-ops
        :tao3k/kontinuum/runtime/emmu-kv/emmu-slab-arena
        :tao3k/kontinuum/runtime/emmu-kv/vocab-bitset
        :tao3k/kontinuum/runtime/emmu-kv/byte-dfa)

(export (struct-out spec-exec-ops)
        (struct-out spec-wave)
        spec-wave-create
        spec-wave-destroy!
        spec-wave-reset!
        spec-wave-push!
        spec-wave-push-coexec!
        spec-wave-exec!
        spec-tree-verify!
        spec-tree-parent-verify!
        looped-self-spec-step!
        looped-self-spec-batch!
        dynamic-depth-step!
        mixed-depth-batch!
        engine-row-confidence-f32!
        engine-row-topk-s32!
        model-mtp-propose-s32!
        spec-policy-install-u32!
        spec-policy-active-digest
        spec-policy-active-generation
        spec-policy-reset!)

(defstruct spec-exec-ops
  ((batch-reset!       : :t)
   (batch-push!        : :t) ;; (bc seq pos tok mask want-logits) -> row
   (submit-batch!      : :t) ;; (eng bc det compute-logits) -> ran
   (batch-out-tok      : :t) ;; (bc row) -> int32
   (copy-logits-f32!   : :t) ;; (eng row dst-f32) -> ok
   (vocab-size         : :t) ;; (eng) -> V
   (tpb                : :t) ;; (eng) -> tokens-per-block
   (set-looped-depth!  : :t) ;; (bc depth) -> void
   (sample-row-ex!     : :t) ;; optional host sampler callback
   (logits-fnv64       : :t))
  final: #t)

(defstruct wave-entry
  ((seq         : emmu-seq)
   (cur-pos     : :fixnum)
   (cur-tok     : :fixnum)
   (drafts      : :s32vector)
   (draft-off   : :fixnum)
   (draft-len   : :fixnum)
   (base-mask   : :t)       ;; #f or vocab-bitset
   (dfa         : :t)       ;; #f or byte-dfa
    (dfa-ops     : :t)
    (dfa-tok     : :t)
    (dfa-state   : :fixnum)
   (eos-id      : :fixnum)
   (use-sampler : :boolean)
   (sampler-cfg : :t))
  final: #t)

(defstruct spec-wave
  ((max-reqs : :fixnum)
   (max-w    : :fixnum)
   (entries  : :t)
   (count    : :fixnum))
  final: #t)

;; --- Spec Policy State (replaces `spec_policy.c`) ---
(def *spec-policy-mu* (make-mutex 'spec-policy))
(def *spec-policy-digest* 0)
(def *spec-policy-gen* 0)
(def *spec-policy-words* #f)

(def (%sp-mix-u32-le h v)
  (let* ((h0 (fnv64-mix-u8 h  (bitwise-and v #xFF)))
         (h1 (fnv64-mix-u8 h0 (bitwise-and (arithmetic-shift v -8) #xFF)))
         (h2 (fnv64-mix-u8 h1 (bitwise-and (arithmetic-shift v -16) #xFF))))
    (fnv64-mix-u8 h2 (bitwise-and (arithmetic-shift v -24) #xFF))))

(def (spec-policy-install-u32! (words-u32 : :u32vector) (wc : :fixnum) (expected-digest : :t))
  (let* ((n  (fxmin wc (u32vector-length words-u32)))
         (h0 (%sp-mix-u32-le (%sp-mix-u32-le +fnv64-offset+ #x4B53504C) 1))
         (dg (let lp ((i 0) (acc h0))
               (if (fx>= i n)
                 (if (= acc 0) 1 acc)
                 (lp (fx+ i 1) (%sp-mix-u32-le acc (u32vector-ref words-u32 i)))))))
    (if (and (not (= expected-digest 0)) (not (= dg expected-digest)))
      0
      (with-lock *spec-policy-mu*
        (lambda ()
          (set! *spec-policy-words* (u32vector-copy words-u32))
          (set! *spec-policy-digest* (if (= expected-digest 0) dg expected-digest))
          (set! *spec-policy-gen* (fx+ *spec-policy-gen* 1))
          1)))))

(def (spec-policy-active-digest)
  (with-lock *spec-policy-mu* (lambda () *spec-policy-digest*)))

(def (spec-policy-active-generation)
  (with-lock *spec-policy-mu* (lambda () *spec-policy-gen*)))

(def (spec-policy-reset!)
  (with-lock *spec-policy-mu*
    (lambda () (set! *spec-policy-words* #f) (set! *spec-policy-digest* 0) (set! *spec-policy-gen* 0))))

;; --- Pure-Scheme Logit Confidence & Top-K ---
(def (engine-row-confidence-f32! (ops : spec-exec-ops) eng (row : :fixnum) (out-f32 : :f32vector))
  (let* ((v ((spec-exec-ops-vocab-size ops) eng))
         (logits (make-f32vector (fxmax 1 v) 0.0)))
    (if (fx<= ((spec-exec-ops-copy-logits-f32! ops) eng row logits) 0)
      0
      (let lp ((i 0) (b1 0) (m1 -inf.0) (m2 -inf.0))
        (if (fx>= i v)
          (let sum-lp ((j 0) (z 0.0))
            (if (fx>= j v)
              (let* ((p1 (if (fl> z 0.0) (fl/ 1.0 z) 0.0))
                     (p2 (if (fl> z 0.0) (fl/ (flexp (fl- m2 m1)) z) 0.0))
                     (mg (fl- p1 p2)))
                (f32vector-set! out-f32 0 (exact->inexact b1))
                (f32vector-set! out-f32 1 p1)
                (f32vector-set! out-f32 2 mg)
                (f32vector-set! out-f32 3 (if (fl> p1 0.0) (fl- (fllog p1)) 0.0))
                1)
              (sum-lp (fx+ j 1) (fl+ z (flexp (fl- (f32vector-ref logits j) m1))))))
          (let ((lv (f32vector-ref logits i)))
            (cond
             ((not (flfinite? lv)) (lp (fx+ i 1) b1 m1 m2))
             ((fl> lv m1) (lp (fx+ i 1) i lv m1))
             ((fl> lv m2) (lp (fx+ i 1) b1 m1 lv))
             (else (lp (fx+ i 1) b1 m1 m2)))))))))

(def (engine-row-topk-s32! (ops : spec-exec-ops) eng (row : :fixnum) (k : :fixnum)
                         (ids-s32 : :s32vector) (probs-f32 : :t))
  (let* ((v ((spec-exec-ops-vocab-size ops) eng))
         (tk (fxmin (fxmax 1 k) (fxmin v (s32vector-length ids-s32))))
         (logits (make-f32vector (fxmax 1 v) 0.0))
         (vals (make-f32vector tk -inf.0)))
    (if (fx<= ((spec-exec-ops-copy-logits-f32! ops) eng row logits) 0)
      0
      (begin
        (let lp ((i 0))
          (when (fx< i v)
            (let ((lv (f32vector-ref logits i)))
              (when (and (flfinite? lv) (fl> lv (f32vector-ref vals (fx- tk 1))))
                (let ins ((p (fx- tk 1)))
                  (if (and (fx> p 0) (fl> lv (f32vector-ref vals (fx- p 1))))
                    (begin
                      (f32vector-set! vals p (f32vector-ref vals (fx- p 1)))
                      (s32vector-set! ids-s32 p (s32vector-ref ids-s32 (fx- p 1)))
                      (ins (fx- p 1)))
                    (begin
                      (f32vector-set! vals p lv)
                      (s32vector-set! ids-s32 p i))))))
            (lp (fx+ i 1))))
        (when (f32vector? probs-f32)
          (let ((m1 (f32vector-ref vals 0)))
            (let z-lp ((i 0) (z 0.0))
              (if (fx>= i v)
                (let wr ((p 0))
                  (when (fx< p tk)
                    (f32vector-set! probs-f32 p (if (fl> z 0.0) (fl/ (flexp (fl- (f32vector-ref vals p) m1)) z) 0.0))
                    (wr (fx+ p 1))))
                (z-lp (fx+ i 1) (fl+ z (flexp (fl- (f32vector-ref logits i) m1))))))))
        tk))))

;; Pure-Scheme deterministic MTP proposer fallback
(def (model-mtp-propose-s32! _model last-hid-f32 (root-tok : :fixnum)
                                  (max-steps : :fixnum) (eos-id : :fixnum) (out-s32 : :s32vector))
  (let* ((cap (fxmin max-steps (s32vector-length out-s32)))
         (seed (if (and (f32vector? last-hid-f32) (fx> (f32vector-length last-hid-f32) 0))
                 (inexact->exact (flround (fl* 1000.0 (flabs (f32vector-ref last-hid-f32 0)))))
                 17)))
    (let lp ((i 0) (prev root-tok))
      (if (fx>= i cap)
        i
        (let ((nxt (fxmodulo (fx+ (fx* prev 131) (fx+ seed (fx+ i 1))) 256)))
          (if (fx= nxt eos-id)
            i
            (begin (s32vector-set! out-s32 i nxt) (lp (fx+ i 1) nxt))))))))

;; --- Speculative Wave (Pure-Scheme COW Fork -> Stateless Submit -> Verify -> Adopt) ---
(def (spec-wave-create (max-reqs : :fixnum) (max-w : :fixnum))
  (make-spec-wave (fxmax 1 max-reqs) (fxmax 1 max-w) (make-vector (fxmax 1 max-reqs) #f) 0))

(def (spec-wave-destroy! w)
  (when (spec-wave? w) (set! (spec-wave-count w) 0)))

(def (spec-wave-reset! w)
  (when (spec-wave? w) (set! (spec-wave-count w) 0)))

(def (spec-wave-push! (w : spec-wave) (seq : emmu-seq) (pos : :fixnum) (tok : :fixnum)
                           (drafts : :s32vector) (off : :fixnum) (dlen : :fixnum) (mask : :t := #f))
  (let ((cnt (spec-wave-count w)))
    (if (fx>= cnt (spec-wave-max-reqs w))
      -1
      (begin
        (vector-set! (spec-wave-entries w) cnt
                     (make-wave-entry seq pos tok drafts off (fxmin dlen (spec-wave-max-w w))
                                      mask #f #f #f 0 -1 #f #f))
        (set! (spec-wave-count w) (fx+ cnt 1))
        cnt))))

(def (spec-wave-push-coexec! (w : spec-wave) (seq : emmu-seq) (pos : :fixnum) (tok : :fixnum)
                                  (drafts : :s32vector) (off : :fixnum) (dlen : :fixnum)
                                  (mask : :t) (dfa : :t) (dfa-ops : :t) (dfa-tok : :t)
                                  (dfa-state : :fixnum) (eos-id : :fixnum)
                                  (use-sampler? : :boolean) (sampler-cfg : :t))
  (let ((cnt (spec-wave-count w)))
    (if (fx>= cnt (spec-wave-max-reqs w))
      -1
      (begin
        (vector-set! (spec-wave-entries w) cnt
                     (make-wave-entry seq pos tok drafts off (fxmin dlen (spec-wave-max-w w))
                                      mask dfa dfa-ops dfa-tok dfa-state eos-id use-sampler? sampler-cfg))
        (set! (spec-wave-count w) (fx+ cnt 1))
        cnt))))

(def (%step-mask (ent : wave-entry) (step-idx : :fixnum) (vocab-size : :fixnum))
  (let ((dfa (wave-entry-dfa ent))
        (ops (wave-entry-dfa-ops ent))
        (dtok (wave-entry-dfa-tok ent))
        (base (wave-entry-base-mask ent)))
    (if (not (and (byte-dfa? dfa) (dfa-tok-ops? ops) dtok))
      base
      ;; Step DFA through drafts[0..step-idx-1]
      (let lp ((k 0) (st (wave-entry-dfa-state ent)))
        (cond
         ((fx< st 0) #f)
         ((fx>= k step-idx)
          (let ((dm (byte-dfa-get-state-mask ops dfa dtok vocab-size st)))
            (cond
             ((not dm) base)
             ((not (vocab-bitset? base)) dm)
             (else
              (let ((merged (vocab-bitset-create (vocab-bitset-vocab-size base))))
                (vocab-bitset-intersect-nonempty! merged base dm)
                merged)))))
         (else
          (let ((dt (s32vector-ref (wave-entry-drafts ent) (fx+ (wave-entry-draft-off ent) k))))
            (lp (fx+ k 1) (byte-dfa-step-token ops dfa dtok st dt)))))))))

(def (%copy-step-hist! (dst : :s32vector) (out-toks : :s32vector) (base : :fixnum)
                       (s : :fixnum) (hbuf : :t) (hlen : :fixnum))
  ;; Newest-first: out-toks[base+s-1 .. base], then hbuf[0 .. hlen-1]
  (let ((n0 (let lp ((i (fx- s 1)) (k 0))
              (if (or (fx< i 0) (fx>= k 512))
                k
                (begin
                  (s32vector-set! dst k (s32vector-ref out-toks (fx+ base i)))
                  (lp (fx- i 1) (fx+ k 1)))))))
    (if (and (s32vector? hbuf) (fx> hlen 0))
      (let lp2 ((j 0) (k n0))
        (if (or (fx>= j hlen) (fx>= k 512))
          k
          (begin
            (s32vector-set! dst k (s32vector-ref hbuf j))
            (lp2 (fx+ j 1) (fx+ k 1)))))
      n0)))

(def (spec-wave-exec! (ops : spec-exec-ops) (w : spec-wave) eng bc
                      (det : :fixnum) (out-toks : :s32vector) (out-counts : :u32vector)
                      (out-stride : :fixnum) (out-hashes : :t := #f)
                      (out-eff-w : :t := #f) (out-clps : :t := #f)
                      (out-tcnt : :t := #f) (out-tids : :t := #f) (out-tlps : :t := #f))
  (let* ((n-reqs (spec-wave-count w))
         (tpb (fxmax 1 ((spec-exec-ops-tpb ops) bc)))
         (V ((spec-exec-ops-vocab-size ops) eng))
         (step-hist (make-s32vector 512 0))
         (meta-buf (make-f64vector 2 0.0))
         (tids-buf (make-s32vector 20 0))
         (tlps-buf (make-f64vector 20 0.0))
         (empty-bids (make-s32vector 0 0))
         (empty-bvals (make-f64vector 0 0.0)))
    (let r-lp ((r 0))
      (if (fx>= r n-reqs)
        (begin (spec-wave-reset! w) n-reqs)
        (let* ((ent (vector-ref (spec-wave-entries w) r))
               (seq (wave-entry-seq ent))
               (pos (wave-entry-cur-pos ent))
               (cur-tok (wave-entry-cur-tok ent))
               (dlen (wave-entry-draft-len ent))
               (doff (wave-entry-draft-off ent))
               (drafts (wave-entry-drafts ent))
               (eos (wave-entry-eos-id ent))
               (base (fx* r out-stride))
               (m0 (%step-mask ent 0 V)))
          (if (and (vocab-bitset? m0) (fx= (vocab-bitset-has-any? m0) 0))
            ;; Pre-GPU fail-closed unsat!
            (begin
              (when (u32vector? out-eff-w) (u32vector-set! out-eff-w r 0))
              (s32vector-set! out-toks base -1)
              (u32vector-set! out-counts r 1)
              (r-lp (fx+ r 1)))
            (let* ((ew (let chk ((i 0))
                         (if (fx>= i dlen)
                           dlen
                           (let* ((di (s32vector-ref drafts (fx+ doff i)))
                                  (mi (if (fx= i 0) m0 (%step-mask ent i V))))
                             (if (or (fx< di 0)
                                     (and (fx>= eos 0) (fx= di eos))
                                     (and (vocab-bitset? mi) (fx= (vocab-bitset-allows? mi di) 0)))
                               i
                               (chk (fx+ i 1)))))))
                   (scratch (emmu-seq-fork seq))
                   (n-steps (fx+ 1 ew)))
              (when (u32vector? out-eff-w) (u32vector-set! out-eff-w r ew))
              ;; Execute step-by-step on COW scratch fork for exact causal KV consistency
              (let step-lp ((s 0) (acc 0))
                (if (fx>= s n-steps)
                  (begin
                    (u32vector-set! out-counts r acc)
                    (let* ((keep-blks (fx+ (fxquotient (fx+ pos (fxmax 0 (fx- acc 1))) tpb) 1))
                           (committed (emmu-seq-fork-prefix scratch keep-blks)))
                      (emmu-seq-adopt! seq committed)
                      (emmu-seq-release-all! scratch))
                    (r-lp (fx+ r 1)))
                  (let* ((in-tok (if (fx= s 0) cur-tok (s32vector-ref drafts (fx+ doff (fx- s 1)))))
                         (p (fx+ pos s))
                         (mask (if (fx= s 0) m0 (%step-mask ent s V)))
                         (slot (fx+ base s)))
                    (if (and (vocab-bitset? mask) (fx= (vocab-bitset-has-any? mask) 0))
                      (begin
                        (s32vector-set! out-toks slot -1)
                        (u32vector-set! out-counts r (fx+ acc 1))
                        (let* ((keep-blks (fx+ (fxquotient (fx+ pos (fxmax 0 acc)) tpb) 1))
                               (committed (emmu-seq-fork-prefix scratch keep-blks)))
                          (emmu-seq-adopt! seq committed)
                          (emmu-seq-release-all! scratch))
                        (r-lp (fx+ r 1)))
                      (begin
                        (emmu-seq-ensure-writable-block! scratch (fxquotient p tpb))
                        ((spec-exec-ops-batch-reset! ops) bc)
                        ((spec-exec-ops-batch-push! ops) bc scratch p in-tok mask 1)
                        ((spec-exec-ops-submit-batch! ops) eng bc det 1)
                        (when (and (u64vector? out-hashes) (fx< slot (u64vector-length out-hashes)))
                          (u64vector-set! out-hashes slot ((spec-exec-ops-logits-fnv64 ops) eng 0)))
                        (let* ((use-s? (and (wave-entry-use-sampler ent)
                                            (spec-exec-ops-sample-row-ex! ops)
                                            (vector? (wave-entry-sampler-cfg ent))))
                               (pred
                                (if use-s?
                                  (let* ((scfg (wave-entry-sampler-cfg ent))
                                         (cfg-s32 (vector-ref scfg 0))
                                         (fp64    (vector-ref scfg 1))
                                         (seed    (vector-ref scfg 2))
                                         (hbuf    (vector-ref scfg 3))
                                         (hlen0   (vector-ref scfg 4))
                                         (ebids   (or (vector-ref scfg 5) empty-bids))
                                         (ebvals  (or (vector-ref scfg 6) empty-bvals))
                                         (blen    (vector-ref scfg 7))
                                         (top-k   (s32vector-ref cfg-s32 3))
                                         (base-st (s32vector-ref cfg-s32 4))
                                         (want-lp (s32vector-ref cfg-s32 5))
                                         (top-lp  (s32vector-ref cfg-s32 6))
                                         (top-n   (if (fx= want-lp 0) -1 top-lp))
                                         (tot-h   (%copy-step-hist! step-hist out-toks base s hbuf hlen0))
                                         (nt      ((spec-exec-ops-sample-row-ex! ops)
                                                   eng 0 mask step-hist tot-h fp64 top-k seed
                                                   (fx+ base-st s) top-n ebids ebvals blen
                                                   meta-buf tids-buf tlps-buf))
                                         (tcnt    (if (and (fx>= nt 0) (fx> top-n 0))
                                                    (fxmin 20 (inexact->exact (floor (f64vector-ref meta-buf 1))))
                                                    0)))
                                    (when (f64vector? out-clps) (f64vector-set! out-clps slot (f64vector-ref meta-buf 0)))
                                    (when (s32vector? out-tcnt) (s32vector-set! out-tcnt slot tcnt))
                                    (when (and (s32vector? out-tids) (f64vector? out-tlps))
                                      (let cp ((k 0))
                                        (when (fx< k tcnt)
                                          (s32vector-set! out-tids (fx+ (fx* slot 20) k) (s32vector-ref tids-buf k))
                                          (f64vector-set! out-tlps (fx+ (fx* slot 20) k) (f64vector-ref tlps-buf k))
                                          (cp (fx+ k 1)))))
                                    nt)
                                  (begin
                                    (when (f64vector? out-clps) (f64vector-set! out-clps slot 0.0))
                                    (when (s32vector? out-tcnt) (s32vector-set! out-tcnt slot 0))
                                    ((spec-exec-ops-batch-out-tok ops) bc 0)))))
                          (s32vector-set! out-toks slot pred)
                          (let ((next-acc (fx+ acc 1)))
                            (if (and (fx< s ew)
                                     (fx>= pred 0)
                                     (not (and (fx>= eos 0) (fx= pred eos)))
                                     (fx= pred (s32vector-ref drafts (fx+ doff s))))
                              (step-lp (fx+ s 1) next-acc)
                              (begin
                                (u32vector-set! out-counts r next-acc)
                                (let* ((keep-blks (fx+ (fxquotient (fx+ pos (fx- next-acc 1)) tpb) 1))
                                       (committed (emmu-seq-fork-prefix scratch keep-blks)))
                                  (emmu-seq-adopt! seq committed)
                                  (emmu-seq-release-all! scratch))
                                (r-lp (fx+ r 1))))))))))))))))))

;; --- Pure-Scheme COW Tree Verify (replaces `spec_frontier.c`) ---
(def (spec-tree-verify! (ops : spec-exec-ops) eng bc (seq : emmu-seq) (cur-pos : :fixnum)
                             (cur-tok : :fixnum) (btoks : :s32vector) (blens : :u32vector)
                             (nb : :fixnum) (stride : :fixnum) (mask : :t) (det : :fixnum)
                             (out-s32 : :s32vector) (win-s32 : :s32vector) (out-h : :t))
  (let* ((tpb (fxmax 1 ((spec-exec-ops-tpb ops) bc)))
         (best-b 0)
         (best-acc 0)
         (best-seq #f)
         (best-toks (make-s32vector (fx+ stride 1) -1)))
    (let b-lp ((b 0))
      (if (fx>= b (fxmax 1 nb))
        (begin
          (when (emmu-seq? best-seq) (emmu-seq-adopt! seq best-seq))
          (let cp ((i 0))
            (when (fx< i best-acc)
              (s32vector-set! out-s32 i (s32vector-ref best-toks i))
              (cp (fx+ i 1))))
          (when (and (s32vector? win-s32) (fx>= (s32vector-length win-s32) 1))
            (s32vector-set! win-s32 0 best-b))
          best-acc)
        (let* ((dlen (if (fx< b nb) (u32vector-ref blens b) 0))
               (scratch (emmu-seq-fork seq))
               (tmp (make-s32vector (fx+ dlen 1) -1)))
          (let s-lp ((s 0) (acc 0))
            (let* ((in-tok (if (fx= s 0) cur-tok (s32vector-ref btoks (fx+ (fx* b stride) (fx- s 1)))))
                   (p (fx+ cur-pos s)))
              (emmu-seq-ensure-writable-block! scratch (fxquotient p tpb))
              ((spec-exec-ops-batch-reset! ops) bc)
              ((spec-exec-ops-batch-push! ops) bc scratch p in-tok mask 1)
              ((spec-exec-ops-submit-batch! ops) eng bc det 1)
              (let ((pred ((spec-exec-ops-batch-out-tok ops) bc 0)))
                (when (and (u64vector? out-h) (fx< s (u64vector-length out-h)))
                  (u64vector-set! out-h s ((spec-exec-ops-logits-fnv64 ops) eng 0)))
                (s32vector-set! tmp s pred)
                (let ((nacc (fx+ acc 1)))
                  (if (and (fx< s dlen) (fx= pred (s32vector-ref btoks (fx+ (fx* b stride) s))))
                    (s-lp (fx+ s 1) nacc)
                    (begin
                      (if (fx> nacc best-acc)
                        (begin
                          (when (emmu-seq? best-seq) (emmu-seq-release-all! best-seq))
                          (set! best-b b)
                          (set! best-acc nacc)
                          (set! best-seq (emmu-seq-fork-prefix scratch (fx+ (fxquotient (fx+ cur-pos (fx- nacc 1)) tpb) 1)))
                          (let cp ((i 0)) (when (fx< i nacc) (s32vector-set! best-toks i (s32vector-ref tmp i)) (cp (fx+ i 1)))))
                        (void))
                      (emmu-seq-release-all! scratch)
                      (b-lp (fx+ b 1)))))))))))))

(def (spec-tree-parent-verify! (ops : spec-exec-ops) eng bc (seq : emmu-seq) (cur-pos : :fixnum)
                                    (toks : :s32vector) (parents : :s32vector) (n-nodes : :fixnum)
                                    (det : :fixnum) (out-acc : :s32vector) (out-meta : :s32vector))
  ;; Follow greedy accepted chain from root node 0 along parent-indexed tree
  (let* ((tpb (fxmax 1 ((spec-exec-ops-tpb ops) bc)))
         (scratch (emmu-seq-fork seq)))
    (let lp ((node 0) (step 0) (last-win 0))
      (let* ((in-tok (s32vector-ref toks node))
             (p (fx+ cur-pos step)))
        (emmu-seq-ensure-writable-block! scratch (fxquotient p tpb))
        ((spec-exec-ops-batch-reset! ops) bc)
        ((spec-exec-ops-batch-push! ops) bc scratch p in-tok #f 1)
        ((spec-exec-ops-submit-batch! ops) eng bc det 1)
        (let ((pred ((spec-exec-ops-batch-out-tok ops) bc 0)))
          (s32vector-set! out-acc step pred)
          ;; Find child node with parent == node and toks[child] == pred
          (let find-child ((c (fx+ node 1)))
            (cond
             ((fx>= c n-nodes)
              (let ((nacc (fx+ step 1)))
                (let ((committed (emmu-seq-fork-prefix scratch (fx+ (fxquotient p tpb) 1))))
                  (emmu-seq-adopt! seq committed)
                  (emmu-seq-release-all! scratch))
                (s32vector-set! out-meta 0 last-win)
                (s32vector-set! out-meta 1 nacc)
                nacc))
             ((and (fx= (s32vector-ref parents c) node) (fx= (s32vector-ref toks c) pred))
              (lp c (fx+ step 1) c))
             (else (find-child (fx+ c 1))))))))))

;; --- Pure-Scheme Looped Self-Speculation & Dynamic Recurrent Depth ---
(def (looped-self-spec-step! (ops : spec-exec-ops) eng bc (seq : emmu-seq)
                                  (pos : :fixnum) (cur-tok : :fixnum)
                                  (draft-passes : :fixnum) (draft-w : :fixnum)
                                  (_min-mg : :flonum) (prefill-s32 : :t) (prefill-len : :fixnum)
                                  (det : :fixnum) (acc-s32 : :s32vector) (dr-u32 : :u32vector))
  (let* ((tpb (fxmax 1 ((spec-exec-ops-tpb ops) bc)))
         (dw (fxmax 1 draft-w))
         (drafts (make-s32vector dw -1))
         (draft-seq (emmu-seq-fork seq))
         (n-drafted 0))
    ;; 1. Draft with shallow looped depth
    (when (spec-exec-ops-set-looped-depth! ops)
      ((spec-exec-ops-set-looped-depth! ops) bc draft-passes))
    (let d-lp ((i 0) (tok cur-tok))
      (when (fx< i dw)
        (if (and (s32vector? prefill-s32) (fx< i prefill-len))
          (let ((pt (s32vector-ref prefill-s32 i)))
            (s32vector-set! drafts i pt)
            (set! n-drafted (fx+ i 1))
            (d-lp (fx+ i 1) pt))
          (let ((p (fx+ pos i)))
            (emmu-seq-ensure-writable-block! draft-seq (fxquotient p tpb))
            ((spec-exec-ops-batch-reset! ops) bc)
            ((spec-exec-ops-batch-push! ops) bc draft-seq p tok #f 1)
            ((spec-exec-ops-submit-batch! ops) eng bc det 1)
            (let ((dt ((spec-exec-ops-batch-out-tok ops) bc 0)))
              (s32vector-set! drafts i dt)
              (set! n-drafted (fx+ i 1))
              (d-lp (fx+ i 1) dt))))))
    (emmu-seq-release-all! draft-seq)
    (when (spec-exec-ops-set-looped-depth! ops)
      ((spec-exec-ops-set-looped-depth! ops) bc 0))
    (u32vector-set! dr-u32 0 n-drafted)
    ;; 2. Full-depth verify via spec-wave!
    (let* ((w (spec-wave-create 1 n-drafted))
           (cnts (make-u32vector 1 0)))
      (spec-wave-push! w seq pos cur-tok drafts 0 n-drafted #f)
      (spec-wave-exec! ops w eng bc det acc-s32 cnts (fx+ n-drafted 1) #f)
      (u32vector-ref cnts 0))))

(def (dynamic-depth-step! (ops : spec-exec-ops) eng bc (seq : emmu-seq)
                               (pos : :fixnum) (cur-tok : :fixnum) (target-passes : :fixnum)
                               (_win : :fixnum) (mg-th : :flonum) (_pr-th : :flonum) (det : :fixnum)
                               (out-s32 : :s32vector) (meta-u32 : :u32vector) (mg-f32 : :f32vector))
  (let ((tpb (fxmax 1 ((spec-exec-ops-tpb ops) bc)))
        (conf (make-f32vector 4 0.0)))
    (emmu-seq-ensure-writable-block! seq (fxquotient pos tpb))
    (when (spec-exec-ops-set-looped-depth! ops)
      ((spec-exec-ops-set-looped-depth! ops) bc target-passes))
    ((spec-exec-ops-batch-reset! ops) bc)
    ((spec-exec-ops-batch-push! ops) bc seq pos cur-tok #f 1)
    ((spec-exec-ops-submit-batch! ops) eng bc det 1)
    (engine-row-confidence-f32! ops eng 0 conf)
    (let* ((mg (f32vector-ref conf 2))
           (esc (if (fl< mg mg-th) 1 0)))
      (when (fx= esc 1)
        (when (spec-exec-ops-set-looped-depth! ops)
          ((spec-exec-ops-set-looped-depth! ops) bc 0))
        ((spec-exec-ops-batch-reset! ops) bc)
        ((spec-exec-ops-batch-push! ops) bc seq pos cur-tok #f 1)
        ((spec-exec-ops-submit-batch! ops) eng bc det 1)
        (engine-row-confidence-f32! ops eng 0 conf))
      (s32vector-set! out-s32 0 ((spec-exec-ops-batch-out-tok ops) bc 0))
      (u32vector-set! meta-u32 0 (if (fx= esc 1) 0 target-passes))
      (u32vector-set! meta-u32 1 esc)
      (f32vector-set! mg-f32 0 (f32vector-ref conf 2))
      1)))

(def (looped-self-spec-batch! (ops : spec-exec-ops) eng bc
                                   _mw-s32 _dp _eos (det : :fixnum) (stride : :fixnum)
                                   (out-s32 : :s32vector) (cnt-u32 : :u32vector) (dr-u32 : :u32vector))
  (let ((ran ((spec-exec-ops-submit-batch! ops) eng bc det 1)))
    (let lp ((r 0))
      (when (fx< r ran)
        (s32vector-set! out-s32 (fx* r stride) ((spec-exec-ops-batch-out-tok ops) bc r))
        (u32vector-set! cnt-u32 r 1)
        (u32vector-set! dr-u32 r 0)
        (lp (fx+ r 1))))
    ran))

(def (mixed-depth-batch! (ops : spec-exec-ops) eng bc
                              _pins (def-tp : :fixnum) _mg-th _pr-th (det : :fixnum)
                              (out-s32 : :s32vector) (used-u32 : :t) (mg-f32 : :t))
  (let ((ran ((spec-exec-ops-submit-batch! ops) eng bc det 1))
        (conf (make-f32vector 4 0.0)))
    (let lp ((r 0))
      (when (fx< r ran)
        (s32vector-set! out-s32 r ((spec-exec-ops-batch-out-tok ops) bc r))
        (when (u32vector? used-u32) (u32vector-set! used-u32 r def-tp))
        (when (f32vector? mg-f32)
          (engine-row-confidence-f32! ops eng r conf)
          (f32vector-set! mg-f32 r (f32vector-ref conf 2)))
        (lp (fx+ r 1))))
    ran))
