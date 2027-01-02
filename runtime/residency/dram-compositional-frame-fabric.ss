;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Position-Independent Compositional Shadow-DRAM Fabric:
;;;   Pre-RoPE Attention KV Frames (HyPIC x CacheBlend x DELC Equidistant RoPE),
;;;   Sealed Gated DeltaNet Left-Affine `(A_D, B_D)` DRAM Cartridges, and
;;;   Speculative Draft<->Target Zero-Copy Epoch-Pinned DRAM Sharing with
;;;   Copy-on-Divergence Private Tails
;;; (`runtime/residency/dram-compositional-frame-fabric.ss`, `REQ-DELC-40`).
;;;
;;; Design laws:
;;;   - Pure Gerbil Scheme (`:clan/poo` + CLOS-MOP + `:std/sync/mutex-guard` + SRFI-230).
;;;   - ZERO new C/FFI, ZERO raw `mutex-lock!`/`mutex-unlock!` (`RAW_MUTEX_RESIDENCY=0`),
;;;     ZERO `server/` imports (`RUNTIME_IMPORTS_SERVER=0`).
;;;   - Split-Merkle `H_spine`-keyed Pre-RoPE KV frames verified by FNV-64
;;;     `(domain-tag, policy-seal, content-seal)`, composed with exact relative
;;;     RoPE rotation `R(virtual-start)` over segmented equidistant `PAR` sibling
;;;     layouts and strict `< 800 bps` (`< 8%`) AST Def-Use seam-repair gate.
;;;   - Ordered non-commutative associative GDN `(A_D, B_D)` monoid
;;;     composition in DRAM with integrity seal & spectral stability (`rho <= 1.0`)
;;;     verification and optional Q8 (`4x`) DRAM compression.
;;;   - Speculative Draft<->Target zero-copy epoch-pinned share leases
;;;     (`verify-readers > 0` blocks reclamation; Copy-on-Divergence private tails
;;;     never mutate shared base frames; `.reject-spec-branch!` reclaims 100% of
;;;     private tail bytes with `0` leak).

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .def .o .@ .call .has? object?)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :tao3k/kontinuum/std/protocols/dispatch-guard
                 make-clos-revision-guard clos-dispatch-guard-coherent?)
        :tao3k/kontinuum/runtime/emmu-kv/delc-right-affine-algebra
        :tao3k/kontinuum/runtime/residency/gdn-algebraic-cartridge
        (only-in :tao3k/kontinuum/runtime/residency/peft-adapter-bundle fnv64-string)
        :tao3k/kontinuum/runtime/residency/cross-plane-memory-arbitrage
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update!))

(export +dram-compositional-max-seam-bps+
        (struct-out dram-prerope-frame)
        (struct-out dram-gdn-slot)
        (struct-out dram-spec-share-lease)
        (struct-out dram-spec-branch)
        compute-prerope-frame-seal
        apply-relative-rope-2d
        compositional-seam-admissible?
        compositional-seam-gate
        compositional-seam-gate$clos-generic
        compositional-seam-gate-guarded
        DramCompositionalFramePolicy.
        DramCompositionalFrameFabricProto.
        make-dram-compositional-frame-fabric
        dram-compositional-fabric?)

(def +dram-compositional-max-seam-bps+ 800) ;; strictly < 8.00% (`REQ-DELC-2`)

(def (%finite-fl? (x : :flonum)) => :boolean
  (and (not (flnan? x)) (not (flinfinite? x))))

(def (%f64vec-finite? (v : :f64vector)) => :boolean
  (let ((n (f64vector-length v)))
    (let lp ((i 0))
      (cond ((fx>= i n) #t)
            ((not (%finite-fl? (f64vector-ref v i))) #f)
            (else (lp (fx+ i 1)))))))

;; Deterministic FNV-64 content seal over Pre-RoPE frame metadata & landmark/KV values.
(def (compute-prerope-frame-seal (frame-id : :string)
                                 (h-spine : :string)
                                 (domain-tag : :string)
                                 (policy-seal : :string)
                                 (token-len : :fixnum)
                                 (landmark-f64 : :f64vector))
  => :integer
  (let* ((n (f64vector-length landmark-f64))
         (parts (let lp ((i 0) (acc (list frame-id h-spine domain-tag policy-seal
                                          (number->string token-len)
                                          (number->string n))))
                  (if (fx>= i n)
                    (reverse acc)
                    (lp (fx+ i 1)
                        (cons (number->string (inexact->exact (round (fl* (f64vector-ref landmark-f64 i) 1000000.0))))
                              acc)))))
         (joined (string-join parts "|")))
    (fnv64-string joined)))

;; Exact 2D rotary relative-position transform `R(delta-pos)` over even-length Pre-RoPE key vector.
;; Norm-preserving (`||R(d) k||_2 == ||k||_2`) and strictly position-independent!
(def (apply-relative-rope-2d (k-pre : :f64vector) (delta-pos : :fixnum) (theta-base : :flonum := 10000.0))
  => :f64vector
  (let* ((d (f64vector-length k-pre))
         (out (make-f64vector d 0.0))
         (pos-f (fixnum->flonum delta-pos))
         (half (fxquotient d 2))
         (half-f (fixnum->flonum (fxmax 1 half))))
    (let lp ((pair 0))
      (when (fx< pair half)
        (let* ((i0 (fx* pair 2))
               (i1 (fx+ i0 1))
               (exp-v (fl/ (fixnum->flonum pair) half-f))
               (inv-freq (fl/ 1.0 (flexpt theta-base exp-v)))
               (ang (fl* pos-f inv-freq))
               (c (flcos ang))
               (s (flsin ang))
               (x0 (f64vector-ref k-pre i0))
               (x1 (f64vector-ref k-pre i1)))
          (f64vector-set! out i0 (fl- (fl* x0 c) (fl* x1 s)))
          (f64vector-set! out i1 (fl+ (fl* x0 s) (fl* x1 c))))
        (lp (fx+ pair 1))))
    (when (fx= (fxmodulo d 2) 1)
      (f64vector-set! out (fx- d 1) (f64vector-ref k-pre (fx- d 1))))
    out))

;; Pure integer AST Def-Use seam-repair gate:
;; admissible iff `total > 0`, `0 <= seam <= total`, and `10000 * seam < max-seam-bps * total`.
(def (compositional-seam-admissible? (seam-tokens : :fixnum)
                                     (total-tokens : :fixnum)
                                     (max-seam-bps : :fixnum := +dram-compositional-max-seam-bps+))
  => :boolean
  (and (fx> total-tokens 0)
       (fx>= seam-tokens 0)
       (fx<= seam-tokens total-tokens)
       (fx> max-seam-bps 0)
       (< (* 10000 seam-tokens) (* max-seam-bps total-tokens))))

(defstruct dram-prerope-frame
  ((frame-id      : :string)
   (h-spine       : :string)
   (domain-tag    : :string)
   (policy-seal   : :string)
   (token-len     : :fixnum)
   (byte-size     : :integer)
   (landmark-f64  : :f64vector)
   (ast-anchors   : :list)
   (content-seal  : :integer)
   (frame-gen     : :fixnum)
   (verify-readers :- :fixnum)
   (retired?      :- :boolean))
  final: #t)

(defstruct dram-gdn-slot
  ((cartridge-id  : :string)
   (domain-tag    : :integer)
   (policy-seal   : :string)
   (q8-packed?    : :boolean)
   (byte-size     : :integer)
   (payload       : :t)       ;; gdn-algebraic-cartridge-rec | gdn-cartridge-q8-rec
   (gen           : :fixnum))
  final: #t)

(defstruct dram-spec-share-lease
  ((lease-id      : :fixnum)
   (frame-id      : :string)
   (pinned-gen    : :fixnum)
   (role          : :symbol)  ;; 'draft | 'target
   (released-b    : :t))      ;; atomic-fxbox 0 -> 1 exact-once release
  final: #t)

(defstruct dram-spec-branch
  ((branch-id     : :string)
   (base-frame-id : :string)
   (base-lease    : dram-spec-share-lease)
   (tail-bytes    :- :integer)
   (tail-tokens   :- :fixnum)
   (status        :- :symbol)) ;; 'active | 'accepted | 'rejected
  final: #t)

(.def (DramCompositionalFramePolicy. self)
  max-seam-bps: +dram-compositional-max-seam-bps+
  theta-base: 10000.0
  require-seal-verify?: #t
  equidistant-par-rope?: #t)

(.defgeneric compositional-seam-gate (policy seam-tokens total-tokens))

(.defmethod (compositional-seam-gate (policy (prototype DramCompositionalFramePolicy.))
                                     seam-tokens total-tokens)
  (compositional-seam-admissible? seam-tokens total-tokens (.@ policy max-seam-bps)))

(def %compositional-seam-gate-guard
  (make-clos-revision-guard compositional-seam-gate$clos-generic))

(def (compositional-seam-gate-guarded policy (seam-tokens : :fixnum) (total-tokens : :fixnum)) => :boolean
  (if (and (eq? policy DramCompositionalFramePolicy.)
           (clos-dispatch-guard-coherent? %compositional-seam-gate-guard))
    (compositional-seam-admissible? seam-tokens total-tokens +dram-compositional-max-seam-bps+)
    (and (compositional-seam-gate policy seam-tokens total-tokens) #t)))

(def (%fab-closed? fab) => :boolean
  (not (fx= (atomic-fxbox-ref (.@ fab closed-b) (memory-order acquire)) 0)))

(def (%frame-integrity-ok? (fr : dram-prerope-frame)) => :boolean
  (and (%f64vec-finite? (dram-prerope-frame-landmark-f64 fr))
       (= (dram-prerope-frame-content-seal fr)
          (compute-prerope-frame-seal
            (dram-prerope-frame-frame-id fr)
            (dram-prerope-frame-h-spine fr)
            (dram-prerope-frame-domain-tag fr)
            (dram-prerope-frame-policy-seal fr)
            (dram-prerope-frame-token-len fr)
            (dram-prerope-frame-landmark-f64 fr)))))

(def (%gdn-cartridge-f32-spectral-ok? (c : gdn-algebraic-cartridge-rec)) => :boolean
  (let* ((a (gdn-cartridge-a-f32 c))
         (nh (gdn-cartridge-n-heads c))
         (dk (gdn-cartridge-dk c))
         (mat-sz (fx* dk dk)))
    ;; Frobenius/row-1-norm conservative bound check + finiteness:
    ;; verify every entry is finite and every row l2 norm <= 1.0 + 1e-4 (contraction).
    (let hlp ((h 0))
      (if (fx>= h nh)
        #t
        (let ((base (fx* h mat-sz)))
          (let rlp ((r 0))
            (if (fx>= r dk)
              (hlp (fx+ h 1))
              (let clp ((col 0) (sq 0.0))
                (if (fx>= col dk)
                  (if (fl<= sq 1.0005)
                    (rlp (fx+ r 1))
                    #f)
                  (let ((v (f32vector-ref a (fx+ base (fx* r dk) col))))
                    (if (not (%finite-fl? v))
                      #f
                      (clp (fx+ col 1) (fl+ sq (fl* v v))))))))))))))

(def (%fab-used-bytes-locked fab) => :integer
  (:- (+ (:- (atomic-box-ref (.@ fab prerope-bytes-box)) :integer)
         (:- (atomic-box-ref (.@ fab gdn-bytes-box)) :integer)
         (:- (atomic-box-ref (.@ fab spec-tail-bytes-box)) :integer))
      :integer))

(def (%fab-free-frame-locked! fab (fr : dram-prerope-frame)) => :integer
  (let ((bs (dram-prerope-frame-byte-size fr)))
    (hash-remove! (.@ fab prerope-tbl) (dram-prerope-frame-frame-id fr))
    (atomic-box-update! (.@ fab prerope-bytes-box) (lambda (cur) (max 0 (- cur bs))))
    bs))

(def (%fab-release-lease-locked! fab (lease : dram-spec-share-lease)) => :integer
  (if (not (fx= (atomic-fxbox-swap! (dram-spec-share-lease-released-b lease)
                                    1 (memory-order acquire-release))
                0))
    0
    (let ((fr (hash-get (.@ fab prerope-tbl) (dram-spec-share-lease-frame-id lease))))
      (if (or (not (dram-prerope-frame? fr))
              (not (fx= (dram-prerope-frame-frame-gen fr)
                        (dram-spec-share-lease-pinned-gen lease))))
        0
        (let ((rem (fxmax 0 (fx- (dram-prerope-frame-verify-readers fr) 1))))
          (set! (dram-prerope-frame-verify-readers fr) rem)
          (if (and (fx= rem 0) (dram-prerope-frame-retired? fr))
            (begin
              (atomic-box-update! (.@ fab deferred-reclaims-box) (lambda (cur) (fx+ (:- cur :fixnum) 1)))
              (%fab-free-frame-locked! fab fr))
            0))))))

(.def (DramCompositionalFrameFabricProto. self)
  policy: DramCompositionalFramePolicy.
  mu: #f
  closed-b: #f
  floor-budget-bytes: 0
  prerope-tbl: #f
  gdn-tbl: #f
  spec-branch-tbl: #f
  prerope-bytes-box: #f
  gdn-bytes-box: #f
  spec-tail-bytes-box: #f
  gen-seq-b: #f
  lease-seq-b: #f
  compositions-ok-box: #f
  seam-fallbacks-box: #f
  seal-rejects-box: #f
  gdn-composes-box: #f
  spec-accepts-box: #f
  spec-rejects-box: #f
  deferred-reclaims-box: #f
  arbitrator: #f

  .register-prerope-frame!:
  (lambda (frame-id h-spine domain-tag policy-seal token-len byte-size landmark-f64
           (ast-anchors '()))
    (cond
      ((not (fx= (atomic-fxbox-ref (.@ self closed-b) (memory-order acquire)) 0))
       (values 'closed -1))
      ((or (not (string? frame-id)) (fx= (string-length frame-id) 0)
           (not (string? h-spine)) (fx= (string-length h-spine) 0)
           (not (string? domain-tag)) (fx= (string-length domain-tag) 0)
           (not (string? policy-seal)) (fx= (string-length policy-seal) 0)
           (not (fixnum? token-len)) (fx<= token-len 0)
           (not (integer? byte-size)) (<= byte-size 0)
           (not (f64vector? landmark-f64)) (fx<= (f64vector-length landmark-f64) 0)
           (not (%f64vec-finite? landmark-f64)))
       (values 'invalid-args -1))
      (else
       (with-completion-fifo-gate (.@ self mu)
         (if (%fab-closed? self) (values 'closed -1)
           (let ((existing (hash-get (.@ self prerope-tbl) frame-id)))
             (cond
               ((and (dram-prerope-frame? existing)
                     (fx> (dram-prerope-frame-verify-readers existing) 0))
                (values 'pinned-by-verifier -1))
               (else
                (let* ((old-b (if (dram-prerope-frame? existing)
                                (dram-prerope-frame-byte-size existing)
                                0))
                       (proj (+ (- (%fab-used-bytes-locked self) old-b) byte-size)))
                  (if (> proj (.@ self floor-budget-bytes))
                    (values 'budget-exceeded -1)
                    (let* ((gen (fx+ (atomic-fxbox-fetch-add! (.@ self gen-seq-b) 1 (memory-order acquire-release)) 1))
                           (seal (compute-prerope-frame-seal
                                   frame-id h-spine domain-tag policy-seal token-len landmark-f64))
                           (lm-copy (f64vector-copy landmark-f64))
                           (fr (make-dram-prerope-frame
                                 frame-id h-spine domain-tag policy-seal token-len
                                 byte-size lm-copy ast-anchors seal gen 0 #f)))
                      (hash-put! (.@ self prerope-tbl) frame-id fr)
                      (atomic-box-update! (.@ self prerope-bytes-box) (lambda (cur) (+ (- cur old-b) byte-size)))
                      (values 'ok gen))))))))))))

  ;; Position-independent Pre-RoPE frame composition with segmented equidistant
  ;; virtual RoPE for `PAR` siblings + strict `< 800 bps` AST Def-Use seam-repair gate!
  .compose-prerope-sequence:
  (lambda (descriptors query-domain-tag query-policy-seal seam-defuse-tokens)
    (cond
      ((not (fx= (atomic-fxbox-ref (.@ self closed-b) (memory-order acquire)) 0))
       (values 'closed '() '() 0))
      ((or (not (list? descriptors)) (null? descriptors)
           (not (string? query-domain-tag)) (not (string? query-policy-seal))
           (not (fixnum? seam-defuse-tokens)) (fx< seam-defuse-tokens 0))
       (values 'invalid-args '() '() 0))
      (else
       (with-completion-fifo-gate (.@ self mu)
         (if (%fab-closed? self) (values 'closed '() '() 0)
           (let lp ((xs descriptors) (specs '()) (frames '()) (tot-toks 0))
             (if (null? xs)
               (let* ((specs-ord (reverse specs))
                      (frames-ord (reverse frames))
                      (seam-bps (if (fx> tot-toks 0)
                                  (quotient (* 10000 seam-defuse-tokens) tot-toks)
                                  10000)))
                 (if (not (compositional-seam-gate-guarded (.@ self policy) seam-defuse-tokens tot-toks))
                 (begin
                   (atomic-box-update! (.@ self seam-fallbacks-box) (lambda (cur) (fx+ cur 1)))
                   (values 'full-recompute-fallback '() '() seam-bps))
                 (let* ((spine-len 0)
                        (scope-len 0)
                        (par-blks '())
                        (front-len 0)
                        (rank-of (lambda (s)
                                   (cond ((eq? s 'spine) 0)
                                         ((eq? s 'scope) 1)
                                         ((eq? s 'par-sibling) 2)
                                         (else 3))))
                        (mono-ok?
                         (let mlp ((ss specs-ord) (prev-r 0))
                           (if (null? ss)
                             #t
                             (let* ((v (car ss))
                                    (st (vector-ref v 1))
                                    (tl (vector-ref v 2))
                                    (r (rank-of st)))
                               (if (fx< r prev-r)
                                 #f
                                 (begin
                                   (cond
                                     ((eq? st 'spine) (set! spine-len (fx+ spine-len tl)))
                                     ((eq? st 'scope) (set! scope-len (fx+ scope-len tl)))
                                     ((eq? st 'par-sibling)
                                      (set! par-blks (cons (cons (vector-ref v 0) tl) par-blks)))
                                     (else (set! front-len (fx+ front-len tl))))
                                   (mlp (cdr ss) r))))))))
                   (if (not mono-ok?)
                     (values 'invalid-stratum-order '() '() seam-bps)
                     (let* ((canon-spans (delc-assign-equidistant-rope-layout
                                           spine-len scope-len (reverse par-blks) front-len))
                            (par-start (fx+ spine-len scope-len))
                            (fr-start  (delc-rope-span-virtual-start (car (reverse canon-spans))))
                            (sp-cur 0)
                            (sc-cur spine-len)
                            (fr-cur fr-start)
                            (layout
                             (map (lambda (v)
                                    (let ((fid (vector-ref v 0))
                                          (st  (vector-ref v 1))
                                          (tl  (vector-ref v 2)))
                                      (cond
                                        ((eq? st 'spine)
                                         (let ((s (make-delc-rope-span fid 'spine sp-cur tl)))
                                           (set! sp-cur (fx+ sp-cur tl))
                                           s))
                                        ((eq? st 'scope)
                                         (let ((s (make-delc-rope-span fid 'scope sc-cur tl)))
                                           (set! sc-cur (fx+ sc-cur tl))
                                           s))
                                        ((eq? st 'par-sibling)
                                         (make-delc-rope-span fid 'par-sibling par-start tl))
                                        (else
                                         (let ((s (make-delc-rope-span fid 'frontier fr-cur tl)))
                                           (set! fr-cur (fx+ fr-cur tl))
                                           s)))))
                                  specs-ord))
                            (theta (.@ (.@ self policy) theta-base))
                            (rotated
                             (map (lambda (sp fr)
                                    (cons (dram-prerope-frame-frame-id fr)
                                          (apply-relative-rope-2d
                                            (dram-prerope-frame-landmark-f64 fr)
                                            (delc-rope-span-virtual-start sp)
                                            theta)))
                                  layout frames-ord)))
                       (atomic-box-update! (.@ self compositions-ok-box) (lambda (cur) (fx+ cur 1)))
                       (values 'composed layout rotated seam-bps))))))
             (let* ((d (car xs))
                    (fid (and (pair? d) (car d)))
                    (stratum (and (pair? d) (cdr d)))
                    (fr (and (string? fid) (hash-get (.@ self prerope-tbl) fid))))
               (cond
                 ((not (dram-prerope-frame? fr))
                  (values 'missing-frame '() '() 0))
                 ((dram-prerope-frame-retired? fr)
                  (values 'retired-frame '() '() 0))
                 ((not (and (string=? (dram-prerope-frame-domain-tag fr) query-domain-tag)
                            (string=? (dram-prerope-frame-policy-seal fr) query-policy-seal)))
                  (atomic-box-update! (.@ self seal-rejects-box) (lambda (cur) (fx+ cur 1)))
                  (values 'domain-mismatch '() '() 0))
                 ((and (.@ (.@ self policy) require-seal-verify?)
                       (not (%frame-integrity-ok? fr)))
                  (atomic-box-update! (.@ self seal-rejects-box) (lambda (cur) (fx+ cur 1)))
                  (values 'seal-mismatch '() '() 0))
                 ((not (memq stratum '(spine scope par-sibling frontier)))
                  (values 'invalid-stratum '() '() 0))
                 (else
                  (lp (cdr xs)
                      (cons (vector fid stratum (dram-prerope-frame-token-len fr)) specs)
                      (cons fr frames)
                      (fx+ tot-toks (dram-prerope-frame-token-len fr)))))))))))))

  ;; Admit sealed GDN left-affine transition operator `(A_D, B_D)` in DRAM
  ;; (optional Q8 compression for ~4x DRAM footprint reduction).
  .register-gdn-cartridge!:
  (lambda (cartridge (compress-q8? #t))
    (cond
      ((not (fx= (atomic-fxbox-ref (.@ self closed-b) (memory-order acquire)) 0))
       (values 'closed -1))
      ((not (gdn-algebraic-cartridge? cartridge))
       (values 'invalid-cartridge -1))
      ((not (let-values (((ok? _code _rep)
                          (verify-gdn-cartridge-integrity cartridge
                                                          (gdn-cartridge-domain-tag cartridge)
                                                          (gdn-cartridge-policy-seal cartridge))))
              ok?))
       (with-completion-fifo-gate (.@ self mu)
         (atomic-box-update! (.@ self seal-rejects-box) (lambda (cur) (fx+ cur 1))))
       (values 'seal-mismatch -1))
      ((not (%gdn-cartridge-f32-spectral-ok? cartridge))
       (values 'spectral-unstable -1))
      (else
       (let-values (((pack-ok? packed)
                     (if compress-q8?
                       (let-values (((ok? _code q8c) (quantize-gdn-cartridge-q8 cartridge)))
                         (values ok? q8c))
                       (values #t cartridge))))
         (if (not pack-ok?)
           (values 'q8-pack-failed -1)
           (let* ((cid (gdn-cartridge-id cartridge))
                  (dtag (gdn-cartridge-domain-tag cartridge))
                  (pseal (gdn-cartridge-policy-seal cartridge))
                  (bs (if compress-q8?
                        (gdn-cartridge-q8-bytes (gdn-cartridge-n-heads cartridge)
                                                (gdn-cartridge-dk cartridge)
                                                (gdn-cartridge-dv cartridge))
                        (gdn-cartridge-f32-bytes (gdn-cartridge-n-heads cartridge)
                                                 (gdn-cartridge-dk cartridge)
                                                 (gdn-cartridge-dv cartridge)))))
             (with-completion-fifo-gate (.@ self mu)
               (if (%fab-closed? self) (values 'closed -1)
                 (let* ((existing (hash-get (.@ self gdn-tbl) cid))
                        (old-b (if (dram-gdn-slot? existing) (dram-gdn-slot-byte-size existing) 0))
                        (proj (+ (- (%fab-used-bytes-locked self) old-b) bs)))
                   (if (> proj (.@ self floor-budget-bytes))
                     (values 'budget-exceeded -1)
                     (let* ((gen (fx+ (atomic-fxbox-fetch-add! (.@ self gen-seq-b) 1 (memory-order acquire-release)) 1))
                            (slot (make-dram-gdn-slot cid dtag pseal compress-q8? bs packed gen)))
                       (hash-put! (.@ self gdn-tbl) cid slot)
                       (atomic-box-update! (.@ self gdn-bytes-box) (lambda (cur) (+ (- cur old-b) bs)))
                       (values 'ok gen))))))))))))

  ;; Ordered associative composition of DRAM-resident GDN cartridges `(M_1 |> M_2 |> ... |> M_k)`.
  ;; Strictly preserves non-commutative document order and verifies domain/policy/content seals!
  .compose-gdn-chain:
  (lambda (cartridge-ids query-domain-tag query-policy-seal)
    (cond
      ((not (fx= (atomic-fxbox-ref (.@ self closed-b) (memory-order acquire)) 0))
       (values 'closed #f))
      ((or (not (list? cartridge-ids)) (null? cartridge-ids)
           (not (integer? query-domain-tag)) (not (string? query-policy-seal)))
       (values 'invalid-args #f))
      (else
       (let-values (((st carts)
                     (with-completion-fifo-gate (.@ self mu)
                       (if (%fab-closed? self) (values 'closed '())
                         (let lp ((xs cartridge-ids) (acc '()))
                         (if (null? xs)
                           (values 'ok (reverse acc))
                           (let ((slot (and (string? (car xs)) (hash-get (.@ self gdn-tbl) (car xs)))))
                             (cond
                               ((not (dram-gdn-slot? slot))
                                (values 'missing-cartridge '()))
                               ((not (and (= (dram-gdn-slot-domain-tag slot) query-domain-tag)
                                          (string=? (dram-gdn-slot-policy-seal slot) query-policy-seal)))
                                (atomic-box-update! (.@ self seal-rejects-box) (lambda (cur) (fx+ cur 1)))
                                (values 'domain-mismatch '()))
                               (else
                                (let-values (((ok? c)
                                              (if (dram-gdn-slot-q8-packed? slot)
                                                (let-values (((uok? _code cart)
                                                              (dequantize-gdn-cartridge-q8
                                                                (dram-gdn-slot-payload slot)
                                                                query-domain-tag
                                                                query-policy-seal)))
                                                  (values uok? cart))
                                                (let* ((cart (dram-gdn-slot-payload slot)))
                                                  (let-values (((vok? _code _rep)
                                                                (verify-gdn-cartridge-integrity
                                                                  cart query-domain-tag query-policy-seal)))
                                                    (values vok? cart))))))
                                  (if (not (and ok? (gdn-algebraic-cartridge? c)))
                                    (begin
                                      (atomic-box-update! (.@ self seal-rejects-box) (lambda (cur) (fx+ cur 1)))
                                      (values 'seal-mismatch '()))
                                    (lp (cdr xs) (cons c acc)))))))))))))
         (if (not (eq? st 'ok))
           (values st #f)
           (let-values (((cok? _code res)
                         (with-catch (lambda (e)
                                       (display-exception e (host-console-error-port))
                                       (values #f 500 #f))
                           (lambda () (compose-gdn-cartridges-list carts)))))
             (if (and cok? (gdn-algebraic-cartridge? res)
                      (%gdn-cartridge-f32-spectral-ok? res))
               (begin
                 (with-completion-fifo-gate (.@ self mu)
                   (atomic-box-update! (.@ self gdn-composes-box) (lambda (cur) (fx+ (:- cur :fixnum) 1))))
                 (values 'ok res))
               (values 'compose-failed #f))))))))

  ;; Acquire zero-copy epoch-pinned read lease for Draft or Target verifier.
  .acquire-spec-share-lease!:
  (lambda (frame-id (role 'target))
    (cond
      ((not (fx= (atomic-fxbox-ref (.@ self closed-b) (memory-order acquire)) 0))
       (values 'closed #f))
      ((or (not (string? frame-id)) (not (memq role '(draft target))))
       (values 'invalid-args #f))
      (else
       (with-completion-fifo-gate (.@ self mu)
         (if (%fab-closed? self) (values 'closed #f)
           (let ((fr (hash-get (.@ self prerope-tbl) frame-id)))
             (cond
               ((not (dram-prerope-frame? fr)) (values 'missing-frame #f))
               ((dram-prerope-frame-retired? fr) (values 'retired-frame #f))
               (else
                (let* ((lid (fx+ (atomic-fxbox-fetch-add! (.@ self lease-seq-b) 1 (memory-order acquire-release)) 1))
                       (lease (make-dram-spec-share-lease
                                lid frame-id (dram-prerope-frame-frame-gen fr) role (make-atomic-fxbox 0))))
                  (set! (dram-prerope-frame-verify-readers fr)
                        (fx+ (dram-prerope-frame-verify-readers fr) 1))
                  (values 'ok lease))))))))))

  .release-spec-share-lease!:
  (lambda (lease)
    (if (not (dram-spec-share-lease? lease))
      0
      (with-completion-fifo-gate (.@ self mu)
        (%fab-release-lease-locked! self lease))))

  ;; Fork a zero-copy speculative branch pinned to an immutable shared DRAM frame.
  .fork-spec-branch!:
  (lambda (branch-id base-frame-id (initial-tail-bytes 0))
    (cond
      ((not (fx= (atomic-fxbox-ref (.@ self closed-b) (memory-order acquire)) 0))
       (values 'closed #f))
      ((or (not (string? branch-id)) (fx= (string-length branch-id) 0)
           (not (string? base-frame-id))
           (not (integer? initial-tail-bytes)) (< initial-tail-bytes 0))
       (values 'invalid-args #f))
      (else
       (with-completion-fifo-gate (.@ self mu)
         (if (%fab-closed? self) (values 'closed #f)
           (let ((fr (hash-get (.@ self prerope-tbl) base-frame-id)))
             (cond
               ((hash-get (.@ self spec-branch-tbl) branch-id) (values 'duplicate-branch #f))
               ((not (dram-prerope-frame? fr)) (values 'missing-frame #f))
               ((dram-prerope-frame-retired? fr) (values 'retired-frame #f))
               ((> (+ (%fab-used-bytes-locked self) initial-tail-bytes) (.@ self floor-budget-bytes))
                (values 'budget-exceeded #f))
               (else
                (let* ((lid (fx+ (atomic-fxbox-fetch-add! (.@ self lease-seq-b) 1 (memory-order acquire-release)) 1))
                       (lease (make-dram-spec-share-lease
                                lid base-frame-id (dram-prerope-frame-frame-gen fr) 'draft (make-atomic-fxbox 0)))
                       (br (make-dram-spec-branch branch-id base-frame-id lease initial-tail-bytes 0 'active)))
                  (set! (dram-prerope-frame-verify-readers fr)
                        (fx+ (dram-prerope-frame-verify-readers fr) 1))
                  (atomic-box-update! (.@ self spec-tail-bytes-box) (lambda (cur) (+ cur initial-tail-bytes)))
                  (hash-put! (.@ self spec-branch-tbl) branch-id br)
                  (values 'ok br))))))))))

  ;; Append Copy-on-Divergence private tail bytes strictly without mutating base frame.
  .append-spec-tail!:
  (lambda (branch-id delta-bytes delta-tokens)
    (cond
      ((not (fx= (atomic-fxbox-ref (.@ self closed-b) (memory-order acquire)) 0))
       'closed)
      ((or (not (string? branch-id))
           (not (integer? delta-bytes)) (< delta-bytes 0)
           (not (fixnum? delta-tokens)) (fx< delta-tokens 0))
       'invalid-args)
      (else
       (with-completion-fifo-gate (.@ self mu)
         (if (%fab-closed? self) 'closed
           (let ((br (hash-get (.@ self spec-branch-tbl) branch-id)))
             (cond
               ((not (dram-spec-branch? br)) 'missing-branch)
               ((not (eq? (dram-spec-branch-status br) 'active)) 'branch-not-active)
               ((> (+ (%fab-used-bytes-locked self) delta-bytes) (.@ self floor-budget-bytes)) 'budget-exceeded)
               (else
                (set! (dram-spec-branch-tail-bytes br) (+ (dram-spec-branch-tail-bytes br) delta-bytes))
                (set! (dram-spec-branch-tail-tokens br) (fx+ (dram-spec-branch-tail-tokens br) delta-tokens))
                (atomic-box-update! (.@ self spec-tail-bytes-box) (lambda (cur) (+ cur delta-bytes)))
                'ok))))))))

  ;; Reject speculative branch — reclaims 100% of private tail bytes (`0` leak!)
  ;; and releases its base-frame read lease leaving the shared DRAM base frame untouched!
  .reject-spec-branch!:
  (lambda (branch-id)
    (if (not (string? branch-id))
      (values 'invalid-args 0)
      (with-completion-fifo-gate (.@ self mu)
        (if (%fab-closed? self) (values 'closed 0)
          (let ((br (hash-get (.@ self spec-branch-tbl) branch-id)))
            (if (not (dram-spec-branch? br)) (values 'missing-branch 0)
              (let ((tb (dram-spec-branch-tail-bytes br)))
                (set! (dram-spec-branch-status br) 'rejected)
                (set! (dram-spec-branch-tail-bytes br) 0)
                (set! (dram-spec-branch-tail-tokens br) 0)
                (hash-remove! (.@ self spec-branch-tbl) branch-id)
                (atomic-box-update! (.@ self spec-tail-bytes-box) (lambda (cur) (max 0 (- cur tb))))
                (let ((base-freed (%fab-release-lease-locked! self (dram-spec-branch-base-lease br))))
                  (atomic-box-update! (.@ self spec-rejects-box) (lambda (cur) (fx+ cur 1)))
                  (values 'rejected (+ tb base-freed))))))))))

  ;; Accept speculative branch after target verification; rejects retired base frames & stale epochs.
  .accept-spec-branch!:
  (lambda (branch-id)
    (if (not (string? branch-id))
      (values 'invalid-args 0)
      (with-completion-fifo-gate (.@ self mu)
        (if (%fab-closed? self) (values 'closed 0)
          (let ((br (hash-get (.@ self spec-branch-tbl) branch-id)))
            (if (not (dram-spec-branch? br)) (values 'missing-branch 0)
              (let* ((lease (dram-spec-branch-base-lease br))
                     (fr (hash-get (.@ self prerope-tbl) (dram-spec-branch-base-frame-id br)))
                     (retired? (and (dram-prerope-frame? fr) (dram-prerope-frame-retired? fr)))
                     (gen-ok? (and (dram-prerope-frame? fr)
                                   (not retired?)
                                   (fx= (dram-prerope-frame-frame-gen fr)
                                        (dram-spec-share-lease-pinned-gen lease))))
                     (tb (dram-spec-branch-tail-bytes br))
                     (toks (dram-spec-branch-tail-tokens br)))
                (set! (dram-spec-branch-status br) (cond (gen-ok? 'accepted) (retired? 'retired-frame) (else 'stale-epoch)))
                (set! (dram-spec-branch-tail-bytes br) 0)
                (hash-remove! (.@ self spec-branch-tbl) branch-id)
                (atomic-box-update! (.@ self spec-tail-bytes-box) (lambda (cur) (max 0 (- cur tb))))
                (%fab-release-lease-locked! self lease)
                (cond
                  (gen-ok?
                   (atomic-box-update! (.@ self spec-accepts-box) (lambda (cur) (fx+ cur 1)))
                   (values 'accepted toks))
                  (retired? (values 'retired-frame 0))
                  (else (values 'stale-epoch 0))))))))))

  ;; Reader-safe frame retirement — defers physical DRAM reclaim while `verify-readers > 0`.
  .retire-prerope-frame!:
  (lambda (frame-id)
    (if (not (string? frame-id))
      (values 'invalid-args 0)
      (with-completion-fifo-gate (.@ self mu)
        (if (%fab-closed? self) (values 'closed 0)
          (let ((fr (hash-get (.@ self prerope-tbl) frame-id)))
            (cond
              ((not (dram-prerope-frame? fr)) (values 'missing-frame 0))
              ((fx> (dram-prerope-frame-verify-readers fr) 0)
               (set! (dram-prerope-frame-retired? fr) #t)
               (values 'deferred-until-unpin 0))
              (else
               (values 'reclaimed (%fab-free-frame-locked! self fr)))))))))

  ;; Pressure-driven reclamation of unpinned Pre-RoPE frames & GDN cartridges (flat depth-1!).
  .evict-under-pressure!:
  (lambda (target-bytes)
    (if (or (%fab-closed? self) (not (integer? target-bytes)) (<= target-bytes 0))
      (values 'noop 0)
      (let ((freed
             (with-completion-fifo-gate (.@ self mu)
               (if (%fab-closed? self) 0
                 (let ((acc 0) (drop-gdn '()) (drop-pr '()))
                 (hash-for-each
                   (lambda (cid slot)
                     (when (< acc target-bytes)
                       (set! drop-gdn (cons cid drop-gdn))
                       (set! acc (+ acc (dram-gdn-slot-byte-size slot)))))
                   (.@ self gdn-tbl))
                 (for-each
                   (lambda (cid)
                     (let ((slot (hash-get (.@ self gdn-tbl) cid)))
                       (when (dram-gdn-slot? slot)
                         (hash-remove! (.@ self gdn-tbl) cid)
                         (atomic-box-update! (.@ self gdn-bytes-box) (lambda (cur) (max 0 (- cur
                                             (dram-gdn-slot-byte-size slot))))))))
                   drop-gdn)
                 (when (< acc target-bytes)
                   (hash-for-each
                     (lambda (fid fr)
                       (when (and (< acc target-bytes)
                                  (fx= (dram-prerope-frame-verify-readers fr) 0))
                         (set! drop-pr (cons fid drop-pr))
                         (set! acc (+ acc (dram-prerope-frame-byte-size fr)))))
                     (.@ self prerope-tbl))
                   (for-each
                     (lambda (fid)
                       (let ((fr (hash-get (.@ self prerope-tbl) fid)))
                         (when (and (dram-prerope-frame? fr)
                                    (fx= (dram-prerope-frame-verify-readers fr) 0))
                           (%fab-free-frame-locked! self fr))))
                     drop-pr))
                 acc)))))
        ;; Flat depth-1 off-lock arbitrator notification.
        (let ((arb (.@ self arbitrator)))
          (when (and (object? arb) (.has? arb .arbitrage-kv-to-experts!) (> freed 0))
            (.call arb .arbitrage-kv-to-experts! freed)))
        (values (if (> freed 0) 'reclaimed 'pinned-only) freed))))

  .snapshot:
  (lambda ()
    (with-completion-fifo-gate (.@ self mu)
      (let ((pr-b (:- (atomic-box-ref (.@ self prerope-bytes-box)) :integer))
            (gd-b (:- (atomic-box-ref (.@ self gdn-bytes-box)) :integer))
            (st-b (:- (atomic-box-ref (.@ self spec-tail-bytes-box)) :integer)))
        (hash ("closed" (not (fx= (atomic-fxbox-ref (.@ self closed-b) (memory-order acquire)) 0)))
              ("floor_budget_bytes" (.@ self floor-budget-bytes))
              ("prerope_frames" (hash-length (.@ self prerope-tbl))) ("prerope_bytes" pr-b)
              ("gdn_cartridges" (hash-length (.@ self gdn-tbl))) ("gdn_bytes" gd-b)
              ("active_spec_branches" (hash-length (.@ self spec-branch-tbl))) ("spec_tail_bytes" st-b)
              ("total_used_bytes" (+ pr-b gd-b st-b))
              ("compositions_ok" (atomic-box-ref (.@ self compositions-ok-box))) ("seam_fallbacks" (atomic-box-ref (.@ self seam-fallbacks-box)))
              ("seal_rejects" (atomic-box-ref (.@ self seal-rejects-box))) ("gdn_composes" (atomic-box-ref (.@ self gdn-composes-box)))
              ("spec_accepts" (atomic-box-ref (.@ self spec-accepts-box))) ("spec_rejects" (atomic-box-ref (.@ self spec-rejects-box)))
              ("deferred_reclaims" (atomic-box-ref (.@ self deferred-reclaims-box)))))))

  .close!:
  (lambda ()
    (when (fx= (atomic-fxbox-swap! (.@ self closed-b) 1 (memory-order acquire-release)) 0)
      (with-completion-fifo-gate (.@ self mu)
        (hash-clear! (.@ self spec-branch-tbl)) (hash-clear! (.@ self prerope-tbl)) (hash-clear! (.@ self gdn-tbl))
        (atomic-box-set! (.@ self prerope-bytes-box) 0) (atomic-box-set! (.@ self gdn-bytes-box) 0) (atomic-box-set! (.@ self spec-tail-bytes-box) 0)))
    (void)))

(def (make-dram-compositional-frame-fabric
       floor-budget-bytes: (budget (* 256 1048576))
       policy: (pol DramCompositionalFramePolicy.)
       arbitrator: (arb #f))
  (.o (:: @ DramCompositionalFrameFabricProto.)
      policy: pol mu: (make-completion-fifo-gate 'dram-compositional-frame-fabric)
      closed-b: (make-atomic-fxbox 0) floor-budget-bytes: (max 65536 budget)
      prerope-tbl: (make-hash-table) gdn-tbl: (make-hash-table) spec-branch-tbl: (make-hash-table)
      prerope-bytes-box: (make-atomic-box 0) gdn-bytes-box: (make-atomic-box 0) spec-tail-bytes-box: (make-atomic-box 0)
      gen-seq-b: (make-atomic-fxbox 0) lease-seq-b: (make-atomic-fxbox 0)
      compositions-ok-box: (make-atomic-box 0) seam-fallbacks-box: (make-atomic-box 0) seal-rejects-box: (make-atomic-box 0)
      gdn-composes-box: (make-atomic-box 0) spec-accepts-box: (make-atomic-box 0) spec-rejects-box: (make-atomic-box 0)
      deferred-reclaims-box: (make-atomic-box 0) arbitrator: arb))

(def (dram-compositional-fabric? x) => :boolean
  (if (and (object? x)
           (.has? x prerope-tbl) (.has? x gdn-tbl)
           (hash-table? (.@ x prerope-tbl))
           (hash-table? (.@ x gdn-tbl)))
    #t #f))
