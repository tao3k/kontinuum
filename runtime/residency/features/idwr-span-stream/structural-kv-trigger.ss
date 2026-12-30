;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/idwr-span-stream/structural-kv-trigger
;;;
;;; Unified 5-Mode Structural KV Trigger Cascade & Bounded Org-Section EMUU-KV
;;; Slab Pool (`Runtime.InferenceContext` StructuralKvHitLattice + C4 + DReD <->
;;; `Runtime.EmmuKv` `emmu-direct-arena` Plane-A seqlock + 1-CB Metal 3 Slabs +
;;; `"EMKV2"` Host-RAM Origin Anchors <-> Six-Law OOPP Uniform Geometry).
;;;
;;; Mechanically certified by:
;;;   `dev/proofs/lean/Runtime/UnifiedStructuralKvTriggerSafety.lean`
;;;   (Theorems 1..6: cascade precedence & non-regression, zero cross-tenant /
;;;    cross-anchor leak, hybrid GDN non-commutative fail-closed `[RED-NEG 72]`,
;;;    SWA arbitrary-offset vs origin-aligned EMKV2 bounds `[RED-NEG 96]`,
;;;    DReD `O(blast_radius)` partial invalidation, and Six-Law OOPP uniform
;;;    KV geometry coexistence `SL-3/SL-4`).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw mutexes, ZERO `Any`.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :std/list/list filter)
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-effective-avail-mib
                 host-memory-telemetry-kernel-pressure-level)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability
                 host-console-error-port)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core
                 c4-fnv1a-64-string)
        (only-in :tao3k/kontinuum/models/mtl-graph/dsl
                 model-session-graph
                 model-session-encode-text
                 model-session-encode-chat-tokens
                 model-session-reset!
                 model-session-prefill-delta!
                 model-session-continue-encoded-with-anchor!)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/epistemic-arena
                 emmu-direct-arena?
                 emmu-arena-create-direct
                 emmu-arena-free-direct!
                 emmu-publish-direct!
                 emmu-dred-invalidate-direct!)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-oopp-compacted?
                 gpu-prog-restore-oopp-cursors!)
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner
                 oopp-prefill-enabled?
                 with-six-law-oopp-context)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/six-law-routing
                 +six-law-track-flat-strict-zero-ulp+
                 +six-law-track-star-causal-routed-top-m+)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/kv-hit-lattice/structural-kv-policy
                 +structural-kv-default-uniform-oopp-cap+
                 +structural-kv-plain-chat-uniform-cap+
                 +structural-kv-max-gpu-slab-bytes+
                 +structural-kv-max-host-anchor-bytes+
                 +structural-kv-min-anchor-tokens+
                 +org-c4-max-checkpoints-per-doc+
                 structural-kv-adaptive-host-anchor-cap-bytes
                 structural-kv-select-cascade-mode
                 structural-kv-admit-section-hit?
                 structural-kv-mount-geometry-admissible?
                 structural-kv-live-oopp-compaction-admitted?
                 structural-kv-uniform-oopp-guard?
                 structural-kv-turn-uniform-oopp-guard?
                 StructuralKvTriggerPolicy.)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-contract
                 ics-org-element-section-spec-id
                 ics-org-element-section-spec-content-digest
                 ics-org-element-section-spec-raw-content-digest
                 ics-org-element-section-spec-raw-text
                 ics-compute-org-dred-blast-radius)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-layer-envelope
                 ics-resolved-turn-envelope
                 ics-resolved-turn-envelope?
                 ics-resolved-turn-envelope-has-org-structure?
                 ics-resolved-turn-envelope-single-user-org?
                 ics-resolved-turn-envelope-anchor-section
                 ics-resolved-turn-envelope-anchor-digest
                 ics-resolved-turn-envelope-canonical-sections
                 ics-resolved-turn-envelope-reordered?
                 ics-resolved-turn-envelope-after-edges
                 ics-resolved-turn-envelope-verify-track
                 ics-resolved-turn-envelope-tenant-tag
                 ics-resolved-turn-envelope-anchor-prefix-wire
                 ics-resolved-turn-envelope-sections-end-wire
                 ics-resolved-turn-envelope-org-spine-spans)
        (only-in :tao3k/kontinuum/runtime/inference-context/features/pyramidal-index/silicon-index
                 ics-emmu-kv-slab-freed?
                 ics-gpu-topology-swa-window
                 ics-gpu-topology-has-gdn-layers?
                 ics-emmu-kv-slab?
                 ics-emmu-kv-slab-total-bytes
                 ics-discover-gpu-topology
                 ics-emmu-kv-slab-mount-admissible?
                 ics-capture-emmu-kv-slab!
                 ics-mount-emmu-kv-slab!
                 ics-free-emmu-kv-slab!)
        (only-in "../../epistemic-emmu-kv-slab-codec.ss"
                 ics-emmu-kv-checkpoint-admissible?
                 ics-physical-emmu-kv-bundle-byte-size
                 ics-capture-physical-emmu-kv-bundle!
                 ics-free-physical-emmu-kv-bundle!
                 ics-encode-physical-emmu-kv-bundle
                 ics-direct-live-mount-emkv2-transient!))

(export
  +structural-kv-default-uniform-oopp-cap+
  +structural-kv-plain-chat-uniform-cap+
  +structural-kv-max-gpu-slab-bytes+
  +structural-kv-max-host-anchor-bytes+
  +structural-kv-min-anchor-tokens+
  +org-c4-max-checkpoints-per-doc+
  structural-kv-select-cascade-mode
  structural-kv-admit-section-hit?
  structural-kv-mount-geometry-admissible?
  structural-kv-live-oopp-compaction-admitted?
  structural-kv-uniform-oopp-guard?
  structural-kv-turn-uniform-oopp-guard?
  StructuralKvTriggerPolicy.
  with-structural-six-law-oopp
  (struct-out structural-section-slab-entry)
  (struct-out structural-anchor-emkv2-entry)
  (struct-out structural-kv-pool)
  create-structural-kv-pool
  structural-kv-pool-clear!
  structural-kv-pool-close!
  structural-kv-pool-dred-invalidate!
  structural-kv-pool-record-hit-mode!
  structural-kv-pool-stats
  structural-kv-compute-anchor-tok-len
  structural-kv-try-execute-turn!
  structural-kv-try-mount-origin-anchor!
  structural-kv-capture-origin-anchor!)

;; Wavefront Six-Law OOPP Uniform Geometry Actuator Wrapper:
;; queries pure `structural-kv-turn-uniform-oopp-guard?` from `Runtime.InferenceContext`
;; and enforces uniform per-layer KV geometry on structural Org turns (`has-structural-org? = #t`)
;; and short/medium plain multi-turn chats (`<= 1024` tokens), while unlocking native
;; Star-Causal OOPP on long plain non-Org prompts (`Pillar8PlainChatOoppAuxCliffAndHorizonLaw.lean`).
(def (with-structural-six-law-oopp
       thunk
       verify-track: (vtrack : :symbol := 'strict-bit-zero-ulp)
       n-pids: (n-pids : :fixnum := 0)
       force-uniform?: (force-uniform? : :boolean := #f)
       org-spine-spans: (spine-spans : :list := '())
       has-structural-org?: (has-org? : :boolean := #t))
  (let* ((uniform? (or force-uniform?
                       (structural-kv-turn-uniform-oopp-guard?
                         has-org? (and (oopp-prefill-enabled?) #t) vtrack n-pids)))
         (sl-track (if uniform?
                     +six-law-track-flat-strict-zero-ulp+
                     +six-law-track-star-causal-routed-top-m+)))
    (with-six-law-oopp-context
      thunk
      verify-track: sl-track
      capturing-emmu-slab?: uniform?
      org-spine-spans: spine-spans)))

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

;; ============================================================================
;; 3. Origin-Aligned Stratum-0 `"EMKV2"` Anchor Capture & 1-CB Mount
;;    (Works for ANY prompt length even > SWA window — Theorem 4!)
;; ============================================================================

(def (structural-kv-compute-anchor-tok-len rt (env : ics-resolved-turn-envelope)
                                           (think? : :boolean) (pids : :list) (n-pids : :fixnum))
  => :fixnum
  (let ((awire (ics-resolved-turn-envelope-anchor-prefix-wire env)))
    (if (or (not (ics-resolved-turn-envelope-has-org-structure? env))
            (fx<= (string-length awire) 0)
            (fx<= n-pids 1))
      0
      (let ((apids (model-session-encode-chat-tokens rt awire think?)))
        (if (list? apids)
          (%lcp-len apids pids (fxmax 0 (fx- n-pids 1)))
          0)))))

(def (structural-kv-capture-origin-anchor!
       (pool : structural-kv-pool) prog
       (tenant-tag : :fixnum) (anchor-dig : :string)
       (anc-toks : :list) (anc-len : :fixnum)
       (doc-key : :string := "")) => :boolean
  (if (or (not (structural-kv-pool? pool)) (not prog)
          (fx< anc-len +structural-kv-min-anchor-tokens+)
          (gpu-prog-oopp-compacted? prog))
    #f
    (using (p pool :- structural-kv-pool)
      (let ((exists?
              (let lp ((xs p.anchor-emkv2s))
                (and (pair? xs)
                     (let ((e (:- (car xs) structural-anchor-emkv2-entry)))
                       (or (and (fx= (structural-anchor-emkv2-entry-tenant-tag e) tenant-tag)
                                (string=? (structural-anchor-emkv2-entry-anchor-digest e) anchor-dig)
                                (fx= (structural-anchor-emkv2-entry-tok-len e) anc-len)
                                (fx= (%lcp-len (structural-anchor-emkv2-entry-toks e) anc-toks anc-len) anc-len))
                           (lp (cdr xs))))))))
        (if exists?
          #t
          (with-catch
            (lambda (e)
              (atomic-fxbox-fetch-add! p.faults-b 1 (memory-order acquire-release))
              (display "[structural-kv-capture] fault: " (host-console-error-port))
              (display-exception e (host-console-error-port))
              (force-output (host-console-error-port))
              #f)
            (lambda ()
              (let ((topo (ics-discover-gpu-topology prog)))
                (if (not (ics-emmu-kv-checkpoint-admissible? topo anc-len))
                  #f
                  (let* ((tel (host-os-detailed-memory-telemetry))
                         (avail-m (host-memory-telemetry-effective-avail-mib tel))
                         (pres-l  (host-memory-telemetry-kernel-pressure-level tel))
                         (eff-cap (structural-kv-adaptive-host-anchor-cap-bytes
                                    avail-m pres-l p.max-host-bytes))
                         (est-b (ics-physical-emmu-kv-bundle-byte-size prog topo anc-len)))
                    ;; Fail-closed critical pressure relief (`pressure >= 2` -> `eff-cap = 0`):
                    ;; release Host-RAM anchors immediately. Under non-critical pressure, an
                    ;; oversized candidate (`est-b > eff-cap`) MUST be rejected BEFORE any LRU
                    ;; eviction so rejected candidates never destroy valid cached canonical prefixes!
                    (cond
                      ((<= eff-cap 0)
                       (let trim ((g 0))
                         (when (and (fx< g 64) (> p.host-anchor-bytes 0)
                                    (%evict-lru-anchor-emkv2! p tenant-tag doc-key anc-len))
                           (trim (fx+ g 1))))
                       #f)
                      ((> est-b eff-cap)
                       #f)
                      (else
                       (let ((bnd #f) (raw #f))
                         (dynamic-wind void
                           (lambda ()
                             (set! bnd (ics-capture-physical-emmu-kv-bundle! prog topo 0 anc-len))
                             (set! raw (ics-encode-physical-emmu-kv-bundle prog topo bnd anc-toks)))
                           (lambda () (when bnd (ics-free-physical-emmu-kv-bundle! prog bnd))))
                         (let ((rlen (if (u8vector? raw) (u8vector-length raw) 0)))
                           (if (or (<= rlen 0) (> rlen eff-cap))
                             #f
                             (begin
                               (let ev ((g 0))
                                 (when (and (fx< g 64) (> (+ p.host-anchor-bytes rlen) eff-cap)
                                            (%evict-lru-anchor-emkv2! p tenant-tag doc-key anc-len))
                                   (ev (fx+ g 1))))
                               (if (> (+ p.host-anchor-bytes rlen) eff-cap)
                                 #f
                                 (begin
                                   (set! p.seq (fx+ p.seq 1))
                                   (set! p.anchor-emkv2s
                                         (cons (make-structural-anchor-emkv2-entry
                                                 tenant-tag anchor-dig anc-toks anc-len raw rlen p.seq doc-key)
                                               p.anchor-emkv2s))
                                   (set! p.host-anchor-bytes (+ p.host-anchor-bytes rlen))
                                   #t))))))))))))))))))

(def (structural-kv-try-mount-origin-anchor!
       (pool : structural-kv-pool) prog
       (tenant-tag : :fixnum) (anchor-dig : :string)
       (pids : :list) (anc-len : :fixnum) (best-live : :fixnum)) => :fixnum
  (if (or (not (structural-kv-pool? pool)) (not prog)
          (fx< anc-len +structural-kv-min-anchor-tokens+)
          (fx<= anc-len best-live))
    0
    (using (p pool :- structural-kv-pool)
      (let* ((anc-toks (%take-k pids anc-len))
             (hit (let lp ((xs p.anchor-emkv2s))
                    (if (null? xs) #f
                      (let ((e (:- (car xs) structural-anchor-emkv2-entry)))
                        (if (and (fx= (structural-anchor-emkv2-entry-tenant-tag e) tenant-tag)
                                 (string=? (structural-anchor-emkv2-entry-anchor-digest e) anchor-dig)
                                 (fx= (structural-anchor-emkv2-entry-tok-len e) anc-len)
                                 (fx= (%lcp-len (structural-anchor-emkv2-entry-toks e) anc-toks anc-len) anc-len))
                          e
                          (lp (cdr xs))))))))
        (if (not hit)
          0
          (with-catch
            (lambda (_e)
              (atomic-fxbox-fetch-add! p.faults-b 1 (memory-order acquire-release))
              0)
            (lambda ()
              (let* ((tb0  (%now-ms))
                     (topo (ics-discover-gpu-topology prog)))
                (let-values (((m-ok? _tb)
                              (ics-direct-live-mount-emkv2-transient!
                                prog topo (structural-anchor-emkv2-entry-raw-u8 hit) anc-toks)))
                  (if (not m-ok?)
                    0
                    (begin
                      (gpu-prog-restore-oopp-cursors! prog anc-len #f #f)
                      (set! p.seq (fx+ p.seq 1))
                      (set! (structural-anchor-emkv2-entry-last-use-seq hit) p.seq)
                      (set! p.last-hit-mode 'mode-1a-star)
                      (set! p.last-blit-ms (flmax 0.0 (fl- (%now-ms) tb0)))
                      (set! p.last-dred-inv 0)
                      (atomic-fxbox-fetch-add! p.mode1a-hits-b 1 (memory-order acquire-release))
                      (atomic-fxbox-fetch-add! p.emkv2-anchor-hits-b 1 (memory-order acquire-release))
                      (atomic-fxbox-fetch-add! p.structural-saved-toks-b anc-len (memory-order acquire-release))
                      anc-len)))))))))))

;; ============================================================================
;; 4. Live Multi-Section 5-Mode Structural EMUU-KV Execution (Mode 1A / 2 / 3)
;; ============================================================================

;; Attempts full section-level Org+C4+EMUU-KV 1-CB assembly for single-turn / Turn-0
;; Org prompts with Stratum-0 Anchor + >= 1 Stratum-1 sibling sections when SWA/GDN
;; geometry is admissible (`total-mounted <= swa-win` or pure Global `swa-win == 0`).
;; Returns `(values handled? total-toks saved-toks mode)` — if `handled?` is `#f`,
;; caller continues seamlessly through Mode-0 / Origin-Anchor / EMKV2 / Cold paths.
(def (structural-kv-try-execute-turn!
       (pool : structural-kv-pool) rt prog
       (env : ics-resolved-turn-envelope)
       (think? : :boolean)
       (pids : :list) (n-pids : :fixnum)
       (best-live : :fixnum)
       (has-rec? : :boolean))
  (if (or (not (structural-kv-pool? pool))
          (not (ics-resolved-turn-envelope? env))
          (not (ics-resolved-turn-envelope-has-org-structure? env))
          (not (ics-resolved-turn-envelope-single-user-org? env))
          (null? (ics-resolved-turn-envelope-canonical-sections env))
          has-rec?)
    (values #f 0 0 'cold-prefill)
    (using (p pool :- structural-kv-pool)
      (let* ((topo      (ics-discover-gpu-topology prog))
             (has-gdn?  (ics-gpu-topology-has-gdn-layers? topo))
             (swa-win   (ics-gpu-topology-swa-window topo))
             (track     (ics-resolved-turn-envelope-verify-track env))
             (ttag      (ics-resolved-turn-envelope-tenant-tag env))
             (anchor    (ics-resolved-turn-envelope-anchor-section env))
             (anc-id    (ics-org-element-section-spec-id anchor))
             (anc-dig   (ics-resolved-turn-envelope-anchor-digest env))
             (anc-rdig  (ics-org-element-section-spec-raw-content-digest anchor))
             (canon     (ics-resolved-turn-envelope-canonical-sections env))
             (reord?    (ics-resolved-turn-envelope-reordered? env))
             (edges     (ics-resolved-turn-envelope-after-edges env)))
        ;; Lean Theorem 3 (`[RED-NEG 72]`): fail closed on reordered siblings with hybrid GDN.
        (if (and has-gdn? reord? (eq? track 'strict-bit-zero-ulp))
          (begin
            (atomic-fxbox-fetch-add! p.gdn-reorder-rejects-b 1 (memory-order acquire-release))
            (values #f 0 0 'cold-prefill))
          (let* ((anc-len  (structural-kv-compute-anchor-tok-len rt env think? pids n-pids))
                 (end-wire (ics-resolved-turn-envelope-sections-end-wire env))
                 (end-pids (if (fx> (string-length end-wire) 0)
                             (model-session-encode-chat-tokens rt end-wire think?)
                             '()))
                 (end-len  (if (list? end-pids) (%lcp-len end-pids pids (fxmax 0 (fx- n-pids 1))) anc-len))
                 (tail-toks (%drop-k pids end-len))
                 (sib-toks-list (map (lambda (s) (model-session-encode-text rt (ics-org-element-section-spec-raw-text s))) canon))
                 (sum-sib  (let lp ((xs sib-toks-list) (a 0)) (if (null? xs) a (lp (cdr xs) (fx+ a (length (car xs)))))))
                 (tot-ctx  (fx+ anc-len sum-sib))
                 (tot-all  (fx+ tot-ctx (length tail-toks))))
            ;; Lean Theorem 4 (`[RED-NEG 96]`): verify BOTH origin Anchor mount AND non-origin
            ;; sibling section mount (`dst-pos = anc-len > 0`, requiring `swa-win == 0 || tot-all <= swa-win`)
            ;; BEFORE doing any GPU prefill or slab capture — zero wasted prefill on SWA > swa-win turns!
            (if (or (fx< anc-len +structural-kv-min-anchor-tokens+)
                    (null? tail-toks)
                    (and (fx> sum-sib 0) (fx> swa-win 0) (fx> tot-all swa-win))
                    (not (ics-emmu-kv-slab-mount-admissible? topo 0 tot-ctx (fxmax 1 tot-all))))
              (values #f 0 0 'cold-prefill)
              ;; Mode 3 DReD `O(blast_radius)` invalidation of edited sections & causal dependents.
              (let* ((dred-inv (structural-kv-pool-dred-invalidate! pool prog ttag anc-dig canon edges))
                     (anc-hit  (%lookup-section-slab pool track ttag anc-dig anc-dig has-gdn? #f))
                     (sib-hits (map (lambda (s)
                                      (%lookup-section-slab
                                        pool track ttag anc-dig
                                        (ics-org-element-section-spec-content-digest s)
                                        has-gdn? reord?))
                                    canon))
                     (n-hit-sib (let lp ((xs sib-hits) (c 0)) (if (null? xs) c (lp (cdr xs) (if (car xs) (fx+ c 1) c)))))
                     (n-tot-sib (length canon))
                     (hit-toks  (+ (if anc-hit (structural-section-slab-entry-token-len anc-hit) 0)
                                   (let lp ((xs sib-hits) (s 0))
                                     (if (null? xs) s
                                       (lp (cdr xs) (if (car xs) (fx+ s (structural-section-slab-entry-token-len (car xs))) s))))))
                     (mode      (cond
                                  ((and anc-hit (fx> dred-inv 0) (fx> n-hit-sib 0)) 'mode-3-diff)
                                  ((and anc-hit reord? (fx>= n-hit-sib 2)) 'mode-2-reorder)
                                  ((and anc-hit (fx> n-hit-sib 0) (fx< n-hit-sib n-tot-sib)) 'mode-3-diff)
                                  ((and anc-hit (fx> n-hit-sib 0)) 'mode-1a-star)
                                  (anc-hit 'mode-1a-star)
                                  (else 'cold-prefill))))
                ;; If live Mode-0 prefix ALREADY covers >= hit-toks AND we already cached all sections, let zero-blit Mode 0 win!
                (if (and (fx> best-live 0) (fx>= best-live hit-toks) anc-hit (fx= n-hit-sib n-tot-sib) (not reord?))
                  (values #f 0 0 'mode-0-prefix)
                  (with-catch
                    (lambda (e)
                      (atomic-fxbox-fetch-add! p.faults-b 1 (memory-order acquire-release))
                      (display "[structural-kv-trigger] section assembly fault: " (host-console-error-port))
                      (display-exception e (host-console-error-port))
                      (values #f 0 0 'cold-prefill))
                    (lambda ()
                      (let ((tb0      (%now-ms))
                            (anc-toks (%take-k pids anc-len))
                            (blit-ms  0.0))
                        ;; 1. Ensure Stratum-0 Anchor slab is cached (reset session cleanly on both hit and miss!).
                        (let* ((valid-anc (and anc-hit
                                               (not (ics-emmu-kv-slab-freed? (structural-section-slab-entry-slab anc-hit)))
                                               (fx= (structural-section-slab-entry-token-len anc-hit) anc-len)
                                               anc-hit))
                               (_reset    (model-session-reset! rt))
                               (anc-ent
                                (or valid-anc
                                    (begin
                                      (with-structural-six-law-oopp
                                        (lambda () (model-session-prefill-delta! rt (%list->s32 anc-toks) anc-len))
                                        verify-track: track n-pids: anc-len force-uniform?: #t
                                        org-spine-spans: (ics-resolved-turn-envelope-org-spine-spans env))
                                      (let* ((gsb (ics-capture-emmu-kv-slab! prog topo 0 anc-len))
                                             (ent (%store-section-slab!
                                                    pool prog ttag anc-dig anc-id anc-dig anc-rdig
                                                    #t anc-toks anc-len gsb '())))
                                        (structural-kv-capture-origin-anchor! pool prog ttag anc-dig anc-toks anc-len)
                                        ent)))))
                          (if (not anc-ent)
                            (values #f 0 0 'cold-prefill)
                            ;; 2. Ensure every canonical sibling section slab is cached (pinning `anc-ent` + `acc`!).
                            (let* ((p-anc   (structural-section-slab-entry-token-len anc-ent))
                                   (anc-sb  (structural-section-slab-entry-slab anc-ent))
                                   (sib-ents
                                     (let lp ((ss canon) (ts sib-toks-list) (hs sib-hits) (acc '()))
                                       (if (null? ss) (reverse acc)
                                         (let* ((sec (car ss)) (stoks (car ts)) (hent (car hs))
                                                (slen (length stoks))
                                                (vh   (and hent
                                                           (not (ics-emmu-kv-slab-freed? (structural-section-slab-entry-slab hent)))
                                                           (fx= (structural-section-slab-entry-token-len hent) slen)
                                                           hent)))
                                           (if vh
                                             (lp (cdr ss) (cdr ts) (cdr hs) (cons vh acc))
                                             (let* ((sid  (ics-org-element-section-spec-id sec))
                                                    (cdig (ics-org-element-section-spec-content-digest sec))
                                                    (rdig (ics-org-element-section-spec-raw-content-digest sec)))
                                               (if (not (ics-mount-emmu-kv-slab! prog topo anc-sb 0 (fx+ p-anc slen)))
                                                 #f
                                                 (begin
                                                   (gpu-prog-restore-oopp-cursors! prog p-anc #f #f)
                                                   (with-structural-six-law-oopp
                                                     (lambda () (model-session-prefill-delta! rt (%list->s32 stoks) (fx+ p-anc slen)))
                                                     verify-track: track n-pids: (fx+ p-anc slen) force-uniform?: #t
                                                     org-spine-spans: (ics-resolved-turn-envelope-org-spine-spans env))
                                                   (let* ((gsb (ics-capture-emmu-kv-slab! prog topo p-anc slen))
                                                          (ent (%store-section-slab!
                                                                 pool prog ttag anc-dig sid cdig rdig
                                                                 #f stoks slen gsb (cons anc-ent acc))))
                                                     (if (not ent) #f
                                                       (lp (cdr ss) (cdr ts) (cdr hs) (cons ent acc)))))))))))))
                              (if (not sib-ents)
                                (values #f 0 0 'cold-prefill)
                                ;; 3. Final 1-CB Assembly of `[Anchor, S_1, S_2, ...]` with checked mounts!
                                (let* ((tm0 (%now-ms))
                                       (m-ok?
                                        (and (ics-mount-emmu-kv-slab! prog topo anc-sb 0 (fxmax 1 tot-all))
                                             (let lp-m ((xs sib-ents) (cur p-anc))
                                               (if (null? xs) (fx= cur tot-ctx)
                                                 (let* ((en (:- (car xs) structural-section-slab-entry))
                                                        (ln (structural-section-slab-entry-token-len en)))
                                                   (and (ics-mount-emmu-kv-slab! prog topo (structural-section-slab-entry-slab en) cur (fxmax 1 tot-all))
                                                        (lp-m (cdr xs) (fx+ cur ln)))))))))
                                  (if (not m-ok?)
                                    (values #f 0 0 'cold-prefill)
                                    (begin
                                      (gpu-prog-restore-oopp-cursors! prog tot-ctx #f #f)
                                      (set! blit-ms (flmax 0.0 (fl- (%now-ms) tm0)))
                                      (let* ((assembled (append anc-toks
                                                                (apply append (map structural-section-slab-entry-token-ids sib-ents))
                                                                tail-toks))
                                             (n-asm     (length assembled)))
                                        (with-structural-six-law-oopp
                                          (lambda ()
                                            (let-values (((tot _st)
                                                          (model-session-continue-encoded-with-anchor!
                                                            rt assembled tot-ctx (fxmax tot-ctx (fx- n-asm 1)) #f)))
                                              (set! p.last-hit-mode mode) (set! p.last-blit-ms blit-ms) (set! p.last-dred-inv dred-inv)
                                              (when (fx> hit-toks 0)
                                                (atomic-fxbox-fetch-add! p.structural-saved-toks-b hit-toks (memory-order acquire-release))
                                                (cond
                                                  ((eq? mode 'mode-2-reorder) (atomic-fxbox-fetch-add! p.mode2-hits-b 1 (memory-order acquire-release)))
                                                  ((eq? mode 'mode-3-diff)    (atomic-fxbox-fetch-add! p.mode3-hits-b 1 (memory-order acquire-release)))
                                                  ((eq? mode 'mode-1a-star)   (atomic-fxbox-fetch-add! p.mode1a-hits-b 1 (memory-order acquire-release)))))
                                              (values #t (:- tot :fixnum) hit-toks mode)))
                                          verify-track: track n-pids: n-asm force-uniform?: #t
                                          org-spine-spans: (ics-resolved-turn-envelope-org-spine-spans env))))))))))))))))))))))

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
