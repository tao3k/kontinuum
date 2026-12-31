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
                 ics-direct-live-mount-emkv2-transient!)
        "./structural-kv-trigger-pool.ss")

(export
  (except-out (import: "./structural-kv-trigger-pool.ss")
              %now-ms
              %list->s32
              %lcp-len
              %take-k
              %drop-k
              %evict-lru-anchor-emkv2!
              %lookup-section-slab
              %store-section-slab!)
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

