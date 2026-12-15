;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Metal Shadow-DRAM Anchor & Compositional Multi-Turn Resume Bridge
;;; (`runtime/residency/device-shadow-anchor-bridge.ss`, `REQ-DELC-43`).
;;;
;;; Bridges `DramCompositionalFrameFabric` (Pre-RoPE Split-Merkle `H_spine` +
;;; sealed GDN Left-Affine `(A_D, B_D)` cartridges) and `DramTierCascadeCoordinator`
;;; (4-tier `'hbm-only` / `'dual-shadow` / `'dram-only` / `'nvme-indexed` cascade)
;;; directly into the live Apple Silicon Metal multi-turn serving & Concave
;;; Residency Circuit Breaker plane:
;;;
;;;   1. Zero-Copy Shadow-DRAM Handoff on Concave Breaker Trip / Hibernation:
;;;      Instead of destructively losing the GPU KV+GDN prefix anchor on `OPEN`,
;;;      demotes `'dual-shadow -> 'dram-only` (`0` bytes copied!) so post-recovery
;;;      turns resume warm from DRAM without cold full re-prefill.
;;;   2. C4-Linearized 4-Tier Compositional Turn Resume:
;;;        Tier 1: `'gpu-exact-prefix` (GPU slot live + exact prefix extension)
;;;        Tier 2: `'dram-shadow-exact` (GPU evicted, DRAM shadow exact prefix match)
;;;        Tier 3: `'dram-compositional-prerope-gdn` (reordered `PAR` sibling blocks
;;;                or edited leaves with intact `H_spine`, `< 800 bps` seam gate)
;;;        Tier 4: `'cold-full-prefill` (fail-closed on seam >= 800 bps / seal miss)
;;;      Plus monotonic multi-turn anchor advance when `saved > 0` extends the prefix.
;;;   3. Strict Cryptographic Tenant Isolation:
;;;      Every anchor is sealed by `(tenant-id, domain-tag, policy-seal)`. Any
;;;      mismatch fails closed (`'tenant-isolation-denied`, `0` cross-tenant reuse).
;;;
;;; Strictly ZERO C/FFI imports, ZERO `server/` imports (`RUNTIME_IMPORTS_SERVER=0`),
;;; ZERO raw `mutex-lock!`/`mutex-unlock!` (`RAW_MUTEX_RESIDENCY=0`).

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .def .o .@ .call .has? object? force-object)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        :tao3k/kontinuum/runtime/residency/dram-compositional-frame-fabric
        :tao3k/kontinuum/runtime/residency/dram-tier-cascade-coordinator
        :tao3k/kontinuum/runtime/residency/gdn-algebraic-cartridge
        (only-in :tao3k/kontinuum/runtime/residency/peft-adapter-bundle fnv64-string))

(export (struct-out metal-anchor-block-spec)
        (struct-out metal-shadow-anchor-entry)
        (struct-out metal-turn-resume-plan)
        MetalShadowAnchorPolicy.
        MetalShadowAnchorCoordinatorProto.
        make-metal-shadow-anchor-coordinator
        metal-shadow-anchor-coordinator?
        classify-anchor-resume-tier
        shadow-anchor-block-specs-from-tokens
        metal-shadow-anchor-teardown-fault-count
        reset-metal-shadow-anchor-teardown-fault-count!)

;; Structured block descriptor for Split-Merkle `H_spine` Pre-RoPE + GDN reuse.
(defstruct metal-anchor-block-spec
  ((block-id     : :string)
   (h-spine      : :string)
   (role         : :symbol)       ;; 'spine | 'scope | 'par-sibling | 'frontier
   (token-len    : :fixnum)
   (byte-size    : :integer)
   (landmark-f64 : :f64vector)
   (gdn-cart-opt : :t))           ;; #f or gdn-algebraic-cartridge
  final: #t)

;; Live per-session Metal GPU + Shadow-DRAM anchor state.
(defstruct metal-shadow-anchor-entry
  ((session-id       : :string)
   (tenant-id        : :string)
   (domain-tag       : :string)
   (gdn-domain-tag   : :integer)
   (policy-seal      : :string)
   (gpu-slot-id      :- :fixnum)   ;; >= 0 when GPU HBM anchor live, -1 when demoted/evicted
   (gpu-slot-epoch   :- :fixnum)
   (cascade-epoch    :- :fixnum)
   (tier             :- :symbol)   ;; 'hbm-only | 'dual-shadow | 'dram-only | 'nvme-indexed
   (anchor-tokens    :- :list)     ;; committed prefix token IDs
   (block-ids        :- :list)     ;; registered Pre-RoPE frame IDs
   (gdn-cart-ids     :- :list)     ;; registered GDN cartridge IDs
   (shadow-bytes     :- :integer)
   (last-advance-gen :- :fixnum))
  final: #t)

;; Result of `.plan-turn-resume` for a single multi-turn request.
(defstruct metal-turn-resume-plan
  ((mode              : :symbol)   ;; 'gpu-exact-prefix | 'dram-shadow-exact |
                                   ;; 'dram-compositional-prerope-gdn | 'cold-full-prefill
   (reason            : :symbol)   ;; 'ok | 'tenant-isolation-denied | 'seam-exceeded | 'no-anchor | 'missing-frame
   (reused-tokens     : :fixnum)
   (gpu-slot-id       : :fixnum)
   (gpu-slot-epoch    : :fixnum)
   (seam-bps          : :fixnum)
   (composed-layout   : :list)     ;; equidistant virtual RoPE layout for compositional resume
   (composed-frames   : :list)     ;; rotated Pre-RoPE frames
   (composed-gdn-opt  : :t)        ;; #f or composed gdn-algebraic-cartridge
   (prefix-tokens     : :list))
  final: #t)

(def (%token-list-prefix? (pref : :list) (full : :list)) => :boolean
  (let lp ((a pref) (b full))
    => :boolean
    (cond ((null? a) #t)
          ((null? b) #f)
          ((fx= (:- (car a) :fixnum) (:- (car b) :fixnum))
           (lp (cdr a) (cdr b)))
          (else #f))))

(def (%string-fnv-int (s : :string)) => :integer
  (max 1 (fnv64-string s)))

;; Pure helper: derive canonical single-spine `metal-anchor-block-spec` from a raw token list
;; when caller uses unstructured `device-graph-span-begin-turn!` (`0` hardcoded keywords).
(def (shadow-anchor-block-specs-from-tokens (session-id : :string)
                                            (tokens : :list)
                                            (bytes-per-tok : :fixnum := 256)) => :list
  (let ((n (length tokens)))
    (if (fx<= n 0)
      '()
      (let* ((sample-str (let lp ((xs tokens) (k 0) (acc (list (number->string n))))
                           (if (or (null? xs) (fx>= k 24))
                             (string-join (reverse acc) ",")
                             (lp (cdr xs) (fx+ k 1)
                                 (cons (number->string (:- (car xs) :fixnum)) acc)))))
             (h-sp (string-append "sp:" (number->string (fnv64-string sample-str))))
             (lm   (make-f64vector 4 0.5)))
        (f64vector-set! lm 0 (fl/ (fixnum->flonum (fxmodulo (fxmax 1 n) 97)) 97.0))
        (f64vector-set! lm 1 (fl/ (fixnum->flonum (fxmodulo (:- (car tokens) :fixnum) 101)) 101.0))
        (f64vector-set! lm 2 0.75)
        (f64vector-set! lm 3 0.25)
        (list (make-metal-anchor-block-spec
                (string-append session-id ":spine")
                h-sp 'spine n (max 256 (* n (fxmax 64 bytes-per-tok))) lm #f))))))

;; ============================================================================
;; 1. C4-Linearized Resume Precedence Policy (`:clan/poo` + CLOS-MOP)
;; ============================================================================

(.def (MetalShadowAnchorPolicy. self)
  max-seam-bps: +dram-compositional-max-seam-bps+
  default-slab-bytes: 4096
  default-sink-count: 2
  compress-gdn-q8?: #t
  enable-monotonic-advance?: #t)
(force-object MetalShadowAnchorPolicy.)

(def %shadow-anchor-teardown-faults (make-atomic-fxbox 0))
(def (metal-shadow-anchor-teardown-fault-count) => :fixnum
  (atomic-fxbox-ref %shadow-anchor-teardown-faults (memory-order acquire)))
(def (reset-metal-shadow-anchor-teardown-fault-count!) => :void
  (atomic-fxbox-set! %shadow-anchor-teardown-faults 0 (memory-order release)) (void))

(.defgeneric classify-anchor-resume-tier (policy gpu-live? shadow-live? exact-prefix? comp-ok? seam-bps))

(.defmethod (classify-anchor-resume-tier (policy (prototype MetalShadowAnchorPolicy.))
                                         gpu-live? shadow-live? exact-prefix? comp-ok? seam-bps)
  (cond
    ((and gpu-live? exact-prefix?) 'gpu-exact-prefix)
    ((and shadow-live? exact-prefix?) 'dram-shadow-exact)
    ((and comp-ok? (fx< seam-bps (.@ policy max-seam-bps))) 'dram-compositional-prerope-gdn)
    (else 'cold-full-prefill)))

;; ============================================================================
;; 2. Live Metal Shadow-DRAM Anchor Coordinator (`:clan/poo`)
;; ============================================================================

(.def (MetalShadowAnchorCoordinatorProto. self)
  policy: MetalShadowAnchorPolicy.
  comp-fabric: #f
  tier-cascade: #f
  owns-children?: #f
  mu: #f
  closed-b: #f
  entries: #f
  advance-gen-b: #f
  shadow-captures-b: #f
  shadow-demotions-b: #f
  shadow-zero-copy-demotions-b: #f
  gpu-exact-hits-b: #f
  shadow-exact-hits-b: #f
  compositional-hits-b: #f
  cold-fallbacks-b: #f
  seam-rejects-b: #f
  tenant-rejects-b: #f
  anchor-advances-b: #f

  ;; Capture or monotonically advance a live Metal GPU prefix anchor into
  ;; Shadow-DRAM (`'hbm-only -> 'dual-shadow`) + Compositional Pre-RoPE/GDN fabric.
  .capture-anchor!:
  (lambda (session-id tenant-id domain-tag policy-seal slot-id slot-epoch tokens
           (block-specs #f) (estimated-bytes 0))
    (cond
      ((not (fx= (atomic-fxbox-ref (.@ self closed-b) (memory-order acquire)) 0))
       'closed)
      ((or (not (string? session-id)) (fx= (string-length session-id) 0)
           (not (string? tenant-id)) (fx= (string-length tenant-id) 0)
           (not (string? domain-tag)) (fx= (string-length domain-tag) 0)
           (not (string? policy-seal)) (fx= (string-length policy-seal) 0)
           (not (fixnum? slot-id)) (fx< slot-id 0)
           (not (fixnum? slot-epoch)) (fx<= slot-epoch 0)
           (not (list? tokens)) (null? tokens))
       'invalid-args)
      (else
       (let* ((cf      (.@ self comp-fabric))
              (tc      (.@ self tier-cascade))
              (pol     (.@ self policy))
              (b-specs (if (and (list? block-specs) (pair? block-specs))
                         block-specs
                         (shadow-anchor-block-specs-from-tokens session-id tokens)))
              (n-toks  (length tokens))
              (slab-b  (.@ pol default-slab-bytes))
              (tot-b   (max slab-b (if (> estimated-bytes 0)
                                     estimated-bytes
                                     (let lp ((xs b-specs) (acc 0))
                                       (if (null? xs) acc
                                         (lp (cdr xs) (+ acc (metal-anchor-block-spec-byte-size (car xs)))))))))
              (n-slabs (fxmax 1 (quotient (+ tot-b slab-b -1) slab-b)))
              (scores  (make-f64vector n-slabs 0.5))
              (gdn-dt  (%string-fnv-int domain-tag)))
         (let lp-s ((i 0))
           (when (fx< i n-slabs)
             (f64vector-set! scores i (if (fx< i 2) 1.0 0.5))
             (lp-s (fx+ i 1))))
         ;; 1. Register Pre-RoPE frames & optional GDN cartridges in Compositional Fabric (off own lock!)
         (let-values (((frame-ids gdn-ids)
                       (let lp ((xs b-specs) (facc '()) (gacc '()))
                         (if (null? xs)
                           (values (reverse facc) (reverse gacc))
                           (let* ((bs  (:- (car xs) metal-anchor-block-spec))
                                  (fid (metal-anchor-block-spec-block-id bs))
                                  (hsp (metal-anchor-block-spec-h-spine bs))
                                  (tln (metal-anchor-block-spec-token-len bs))
                                  (bsz (metal-anchor-block-spec-byte-size bs))
                                  (lm  (metal-anchor-block-spec-landmark-f64 bs))
                                  (gc  (metal-anchor-block-spec-gdn-cart-opt bs)))
                             (let-values (((fst _fgen)
                                           (.call cf .register-prerope-frame!
                                                  fid hsp domain-tag policy-seal tln bsz lm)))
                               (let ((facc2 (if (eq? fst 'ok) (cons fid facc) facc))
                                     (gacc2 (if (gdn-algebraic-cartridge? gc)
                                              (let-values (((gst _ggen)
                                                            (.call cf .register-gdn-cartridge!
                                                                   gc (.@ pol compress-gdn-q8?))))
                                                (if (eq? gst 'ok)
                                                  (cons (gdn-cartridge-id gc) gacc)
                                                  gacc))
                                              gacc)))
                                 (lp (cdr xs) facc2 gacc2))))))))
           ;; 2. Register HBM sequence & attach clean CoW DRAM shadow in 3-tier cascade (off own lock!)
           (let* ((reg-st (.call tc .register-hbm-sequence!
                                 session-id n-slabs slab-b scores (.@ pol default-sink-count)))
                  (sh-st  (if (eq? reg-st 'ok)
                            (.call tc .attach-clean-dram-shadow! session-id)
                            reg-st))
                  (tier   (if (or (eq? sh-st 'ok) (eq? sh-st 'already-shadowed))
                            'dual-shadow
                            'hbm-only))
                  (sh-b   (if (eq? tier 'dual-shadow) (* n-slabs slab-b) 0)))
             ;; 3. Atomically record session anchor entry (monotonically advancing generation)
             (with-completion-fifo-gate (.@ self mu)
               (let* ((prev (hash-get (.@ self entries) session-id))
                      (was-adv? (and (metal-shadow-anchor-entry? prev)
                                     (fx> n-toks (length (metal-shadow-anchor-entry-anchor-tokens prev)))))
                      (c-ep (cond
                              ((and (metal-shadow-anchor-entry? prev) (eq? reg-st 'ok))
                               (fx+ (metal-shadow-anchor-entry-cascade-epoch prev) 1))
                              ((metal-shadow-anchor-entry? prev)
                               (metal-shadow-anchor-entry-cascade-epoch prev))
                              (else 1)))
                      (agen (fx+ (atomic-fxbox-fetch-add! (.@ self advance-gen-b) 1 (memory-order acquire-release)) 1))
                      (ent  (make-metal-shadow-anchor-entry
                              session-id tenant-id domain-tag gdn-dt policy-seal
                              slot-id slot-epoch c-ep tier tokens
                              frame-ids gdn-ids sh-b agen)))
                 (hash-put! (.@ self entries) session-id ent)
                 (atomic-fxbox-fetch-add! (.@ self shadow-captures-b) 1 (memory-order relaxed))
                 (when was-adv?
                   (atomic-fxbox-fetch-add! (.@ self anchor-advances-b) 1 (memory-order relaxed)))
                 tier))))))))

  ;; Called on Concave Circuit Breaker `OPEN` trip or track hibernation.
  ;; Drops GPU HBM ownership cleanly (`gpu-slot-id := -1`) while preserving the
  ;; Shadow-DRAM anchor (`'dual-shadow -> 'dram-only`, `0` bytes copied!).
  .demote-on-breaker-trip!:
  (lambda (session-id)
    (if (not (fx= (atomic-fxbox-ref (.@ self closed-b) (memory-order acquire)) 0))
      (values 'closed 0)
      (let-values (((found? c-ep old-tier)
                    (with-completion-fifo-gate (.@ self mu)
                      (let ((ent (and (string? session-id) (hash-get (.@ self entries) session-id))))
                        (if (metal-shadow-anchor-entry? ent)
                          (begin
                            (set! (metal-shadow-anchor-entry-gpu-slot-id ent) -1)
                            (values #t
                                    (metal-shadow-anchor-entry-cascade-epoch ent)
                                    (metal-shadow-anchor-entry-tier ent)))
                          (values #f 0 'none))))))
        (if (not found?)
          (values 'missing-session 0)
          (let-values (((st copied)
                        (if (or (eq? old-tier 'dual-shadow) (eq? old-tier 'hbm-only))
                          (.call (.@ self tier-cascade) .drop-hbm-to-dram! session-id c-ep)
                          (values 'already-dram 0))))
            (with-completion-fifo-gate (.@ self mu)
              (let ((ent (hash-get (.@ self entries) session-id)))
                (when (metal-shadow-anchor-entry? ent)
                  (when (or (eq? st 'zero-copy-shadow-redrop) (eq? st 'copied-to-dram) (eq? st 'already-dram))
                    (set! (metal-shadow-anchor-entry-tier ent) 'dram-only)))))
            (atomic-fxbox-fetch-add! (.@ self shadow-demotions-b) 1 (memory-order relaxed))
            (when (eq? st 'zero-copy-shadow-redrop)
              (atomic-fxbox-fetch-add! (.@ self shadow-zero-copy-demotions-b) 1 (memory-order relaxed)))
            (values st copied))))))

  ;; Compute C4-linearized 4-tier turn resume plan.
  ;; Strictly verifies `(tenant-id, domain-tag, policy-seal)` before ANY reuse!
  .plan-turn-resume:
  (lambda (session-id tenant-id domain-tag policy-seal next-tokens
           (next-block-specs #f) (seam-defuse-tokens 0))
    (if (not (fx= (atomic-fxbox-ref (.@ self closed-b) (memory-order acquire)) 0))
      (make-metal-turn-resume-plan 'cold-full-prefill 'closed 0 -1 0 0 '() '() #f '())
      (let ((ent (with-completion-fifo-gate (.@ self mu)
                   (and (string? session-id) (hash-get (.@ self entries) session-id)))))
        (cond
          ((not (metal-shadow-anchor-entry? ent))
           (atomic-fxbox-fetch-add! (.@ self cold-fallbacks-b) 1 (memory-order relaxed))
           (make-metal-turn-resume-plan 'cold-full-prefill 'no-anchor 0 -1 0 0 '() '() #f '()))
          ;; Cryptographic & tenant isolation gate — fail closed on ANY mismatch!
          ((or (not (string? tenant-id))
               (not (string=? tenant-id (metal-shadow-anchor-entry-tenant-id ent)))
               (not (string? domain-tag))
               (not (string=? domain-tag (metal-shadow-anchor-entry-domain-tag ent)))
               (not (string? policy-seal))
               (not (string=? policy-seal (metal-shadow-anchor-entry-policy-seal ent))))
           (atomic-fxbox-fetch-add! (.@ self tenant-rejects-b) 1 (memory-order relaxed))
           (atomic-fxbox-fetch-add! (.@ self cold-fallbacks-b) 1 (memory-order relaxed))
           (make-metal-turn-resume-plan 'cold-full-prefill 'tenant-isolation-denied 0 -1 0 0 '() '() #f '()))
          (else
           (let* ((pref     (metal-shadow-anchor-entry-anchor-tokens ent))
                  (plen     (length pref))
                  (nlen     (if (list? next-tokens) (length next-tokens) 0))
                  (exact?   (and (fx> plen 0) (fx< plen nlen) (%token-list-prefix? pref next-tokens)))
                  (gpu-id   (metal-shadow-anchor-entry-gpu-slot-id ent))
                  (gpu-ep   (metal-shadow-anchor-entry-gpu-slot-epoch ent))
                  (gpu-ok?  (fx>= gpu-id 0))
                  (tier     (metal-shadow-anchor-entry-tier ent))
                  (sh-ok?   (or (eq? tier 'dram-only) (eq? tier 'dual-shadow))))
             (cond
               ;; Tier 1: Live GPU HBM exact prefix anchor hit
               ((and gpu-ok? exact?)
                (atomic-fxbox-fetch-add! (.@ self gpu-exact-hits-b) 1 (memory-order relaxed))
                (make-metal-turn-resume-plan
                  'gpu-exact-prefix 'ok plen gpu-id gpu-ep 0 '() '() #f pref))
               ;; Tier 2: Shadow-DRAM warm exact prefix resume after breaker trip/eviction
               ((and sh-ok? exact?)
                (atomic-fxbox-fetch-add! (.@ self shadow-exact-hits-b) 1 (memory-order relaxed))
                (make-metal-turn-resume-plan
                  'dram-shadow-exact 'ok plen -1 gpu-ep 0 '() '() #f pref))
               ;; Tier 3: Position-independent Pre-RoPE + GDN compositional reuse
               ((and (list? next-block-specs) (pair? next-block-specs))
                (let* ((descs (map (lambda (bs)
                                     (let ((b (:- bs metal-anchor-block-spec)))
                                       (cons (metal-anchor-block-spec-block-id b)
                                             (metal-anchor-block-spec-role b))))
                                   next-block-specs))
                       (gdn-ids (let lp ((xs next-block-specs) (acc '()))
                                  (if (null? xs) (reverse acc)
                                    (let ((gc (metal-anchor-block-spec-gdn-cart-opt (car xs))))
                                      (if (gdn-algebraic-cartridge? gc)
                                        (lp (cdr xs) (cons (gdn-cartridge-id gc) acc))
                                        (lp (cdr xs) acc)))))))
                  (let-values (((cst layout frames seam-bps)
                                (.call (.@ self comp-fabric) .compose-prerope-sequence
                                       descs domain-tag policy-seal (fxmax 0 seam-defuse-tokens))))
                    (if (not (eq? cst 'composed))
                      (begin
                        (when (eq? cst 'full-recompute-fallback)
                          (atomic-fxbox-fetch-add! (.@ self seam-rejects-b) 1 (memory-order relaxed)))
                        (atomic-fxbox-fetch-add! (.@ self cold-fallbacks-b) 1 (memory-order relaxed))
                        (make-metal-turn-resume-plan
                          'cold-full-prefill
                          (if (eq? cst 'full-recompute-fallback) 'seam-exceeded cst)
                          0 -1 0 seam-bps '() '() #f '()))
                      (let-values (((gok? gcomp)
                                    (if (null? gdn-ids)
                                      (values #t #f)
                                      (let-values (((gst c)
                                                    (.call (.@ self comp-fabric) .compose-gdn-chain
                                                           gdn-ids
                                                           (metal-shadow-anchor-entry-gdn-domain-tag ent)
                                                           policy-seal)))
                                        (values (eq? gst 'ok) c)))))
                        (if (not gok?)
                          (begin
                            (atomic-fxbox-fetch-add! (.@ self cold-fallbacks-b) 1 (memory-order relaxed))
                            (make-metal-turn-resume-plan
                              'cold-full-prefill 'gdn-compose-failed 0 -1 0 seam-bps '() '() #f '()))
                          (let ((reused (let lp ((xs next-block-specs) (acc 0))
                                          (if (null? xs) acc
                                            (lp (cdr xs)
                                                (fx+ acc (metal-anchor-block-spec-token-len (car xs))))))))
                            (atomic-fxbox-fetch-add! (.@ self compositional-hits-b) 1 (memory-order relaxed))
                            (make-metal-turn-resume-plan
                              'dram-compositional-prerope-gdn 'ok reused -1 gpu-ep
                              seam-bps layout frames gcomp '()))))))))
               (else
                (atomic-fxbox-fetch-add! (.@ self cold-fallbacks-b) 1 (memory-order relaxed))
                (make-metal-turn-resume-plan
                  'cold-full-prefill 'prefix-mismatch 0 -1 0 0 '() '() #f '())))))))))

  ;; Pressure-driven reclamation wired into `memory-governor-tick!`:
  ;; sheds Stage-1 dual shadows first (`0` recompute loss) and trims unused Pre-RoPE frames.
  .reclaim-shadow-under-pressure!:
  (lambda (target-bytes)
    (if (not (fx= (atomic-fxbox-ref (.@ self closed-b) (memory-order acquire)) 0))
      0
      (let* ((f1 (.call (.@ self tier-cascade) .reclaim-dram-under-pressure! target-bytes))
             (rem (max 0 (- target-bytes f1)))
             (f2 (if (> rem 0)
                   (.call (.@ self comp-fabric) .evict-under-pressure! rem)
                   0)))
        (+ f1 f2))))

  ;; Cleanly retire a Metal session's anchor & deferred Pre-RoPE frames on handle close.
  .retire-session!:
  (lambda (session-id)
    (let ((fids (with-completion-fifo-gate (.@ self mu)
                  (let ((ent (and (string? session-id) (hash-get (.@ self entries) session-id))))
                    (if (metal-shadow-anchor-entry? ent)
                      (let ((ids (metal-shadow-anchor-entry-block-ids ent)))
                        (hash-remove! (.@ self entries) session-id)
                        ids)
                      '())))))
      (for-each
        (lambda (fid)
          (.call (.@ self comp-fabric) .retire-prerope-frame! fid))
        fids)
      (void)))

  .session-info:
  (lambda (session-id)
    (with-completion-fifo-gate (.@ self mu)
      (let ((ent (and (string? session-id) (hash-get (.@ self entries) session-id))))
        (if (metal-shadow-anchor-entry? ent)
          `((tier            . ,(metal-shadow-anchor-entry-tier ent))
            (gpu-slot-id     . ,(metal-shadow-anchor-entry-gpu-slot-id ent))
            (gpu-slot-epoch  . ,(metal-shadow-anchor-entry-gpu-slot-epoch ent))
            (anchor-len      . ,(length (metal-shadow-anchor-entry-anchor-tokens ent)))
            (block-count     . ,(length (metal-shadow-anchor-entry-block-ids ent)))
            (gdn-count       . ,(length (metal-shadow-anchor-entry-gdn-cart-ids ent)))
            (shadow-bytes    . ,(metal-shadow-anchor-entry-shadow-bytes ent))
            (advance-gen     . ,(metal-shadow-anchor-entry-last-advance-gen ent)))
          #f))))

  .snapshot:
  (lambda ()
    (let ((n-sess (with-completion-fifo-gate (.@ self mu) (hash-length (.@ self entries)))))
      `((active-sessions            . ,n-sess)
        (shadow-captures            . ,(atomic-fxbox-ref (.@ self shadow-captures-b) (memory-order acquire)))
        (shadow-demotions           . ,(atomic-fxbox-ref (.@ self shadow-demotions-b) (memory-order acquire)))
        (shadow-zero-copy-demotions . ,(atomic-fxbox-ref (.@ self shadow-zero-copy-demotions-b) (memory-order acquire)))
        (gpu-exact-hits             . ,(atomic-fxbox-ref (.@ self gpu-exact-hits-b) (memory-order acquire)))
        (shadow-exact-hits          . ,(atomic-fxbox-ref (.@ self shadow-exact-hits-b) (memory-order acquire)))
        (compositional-hits         . ,(atomic-fxbox-ref (.@ self compositional-hits-b) (memory-order acquire)))
        (cold-fallbacks             . ,(atomic-fxbox-ref (.@ self cold-fallbacks-b) (memory-order acquire)))
        (seam-rejects               . ,(atomic-fxbox-ref (.@ self seam-rejects-b) (memory-order acquire)))
        (tenant-rejects             . ,(atomic-fxbox-ref (.@ self tenant-rejects-b) (memory-order acquire)))
        (anchor-advances            . ,(atomic-fxbox-ref (.@ self anchor-advances-b) (memory-order acquire)))
        (teardown-faults            . ,(metal-shadow-anchor-teardown-fault-count)))))

  .close!:
  (lambda ()
    (when (fx= (atomic-fxbox-swap! (.@ self closed-b) 1 (memory-order acquire-release)) 0)
      (with-completion-fifo-gate (.@ self mu)
        (hash-clear! (.@ self entries)))
      (when (.@ self owns-children?)
        (with-catch
          (lambda (_e)
            (atomic-fxbox-fetch-add! %shadow-anchor-teardown-faults 1 (memory-order relaxed))
            (void))
          (lambda () (.call (.@ self tier-cascade) .close!)))
        (with-catch
          (lambda (_e)
            (atomic-fxbox-fetch-add! %shadow-anchor-teardown-faults 1 (memory-order relaxed))
            (void))
          (lambda () (.call (.@ self comp-fabric) .close!)))))
    (void)))
(force-object MetalShadowAnchorCoordinatorProto.)

(def (make-metal-shadow-anchor-coordinator
       policy: (pol MetalShadowAnchorPolicy.)
       comp-fabric: (cf-opt #f)
       tier-cascade: (tc-opt #f)
       floor-budget-bytes: (floor-b (* 64 1048576)))
  (let* ((owns? (not (and (dram-compositional-fabric? cf-opt)
                          (dram-tier-cascade-coordinator? tc-opt))))
         (cf    (if (dram-compositional-fabric? cf-opt)
                  cf-opt
                  (make-dram-compositional-frame-fabric floor-budget-bytes: floor-b)))
         (tc    (if (dram-tier-cascade-coordinator? tc-opt)
                  tc-opt
                  (make-dram-tier-cascade-coordinator
                    floor-budget-bytes: floor-b
                    bank-bytes: (max 65536 (quotient floor-b 8))))))
    (let ((o (.o (:: @ MetalShadowAnchorCoordinatorProto.)
      policy: pol
      comp-fabric: cf
      tier-cascade: tc
      owns-children?: owns?
      mu: (make-completion-fifo-gate 'metal-shadow-anchor-coord)
      closed-b: (make-atomic-fxbox 0)
      entries: (make-hash-table)
      advance-gen-b: (make-atomic-fxbox 0)
      shadow-captures-b: (make-atomic-fxbox 0)
      shadow-demotions-b: (make-atomic-fxbox 0)
      shadow-zero-copy-demotions-b: (make-atomic-fxbox 0)
      gpu-exact-hits-b: (make-atomic-fxbox 0)
      shadow-exact-hits-b: (make-atomic-fxbox 0)
      compositional-hits-b: (make-atomic-fxbox 0)
      cold-fallbacks-b: (make-atomic-fxbox 0)
      seam-rejects-b: (make-atomic-fxbox 0)
      tenant-rejects-b: (make-atomic-fxbox 0)
      anchor-advances-b: (make-atomic-fxbox 0))))
      (force-object o) o)))

(def (metal-shadow-anchor-coordinator? x) => :boolean
  (if (and (object? x)
           (.has? x comp-fabric) (.has? x tier-cascade) (.has? x entries)
           (.@ x comp-fabric) (.@ x tier-cascade) (.@ x entries))
    #t
    #f))
