;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Decode.Features.StructuralGrammar
;;; Module:    `thought-graph-capsule-packstore.ss` (RFC-0004 §3.2.3 & §3.6)
;;;
;;; Inference-Engine-Native Crash-Atomic Alternating A/B Superblock Epistemic
;;; Capsule Cache & `ShortCircuitEmmu.` `L0 Morphism TLB` Warm-Boot Engine (`bts7b`):
;;;   1. 100% Public-Surface Reuse of `EpistemicSlabPackStore.` (`std/algorithms/
;;;      epistemic-slab-packstore.ss`), `crc32c-subu8vector`, and `Std.Ops` LE cursors:
;;;      Persists `<= 2 KB` (`220-282 B`) Certified Lemma Capsules `(X_lemma, F_ASCENT*)`
;;;      instead of `50-200 MB` unportable raw KV tensors.
;;;   2. Paired Castagnoli `CRC32C` Wire Sidecar + Alternating `superblock_{a,b}.bin`:
;;;      Survives `SIGKILL` at `'after-pack` or `'after-manifest-tmp` and bit-rot in the
;;;      newest generation by automatically falling back to the intact alternate A/B
;;;      generation (`'hydrated-ab-fallback`).
;;;   3. Zero-Trust Re-Verification & ASLR-Safe `L0 Morphism TLB` Warm-Boot:
;;;      Zero raw Gambit closure pointers touch disk; every hydrated capsule is
;;;      re-verified through the 9-gate `verify-thought-lemma-capsule-firewall` against
;;;      live `(spec, lineage-epoch)` before entering the engine cache or `L0` TLB.
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO `server/` imports, ZERO `Any`.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/ops/hash-ops crc32c-subu8vector)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-le! u8-ref-u32-le)
        :tao3k/kontinuum/std/algorithms/epistemic-tlb-slab
        :tao3k/kontinuum/std/algorithms/epistemic-slab-packstore
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu
        :tao3k/kontinuum/reasoning/temporal-causality/think-risk-semiring
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        "thought-graph-ast.ss"
        "thought-graph-ascent-coupling.ss"
        "thought-graph-wy-fold.ss"
        "thought-graph-lemma-capsule.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-file-info-size host-file-info-type host-storage-create-directory* host-storage-delete-file host-storage-file-exists? host-storage-file-info host-storage-open-input-file host-storage-open-output-file host-storage-rename-file)
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-process-current-pid)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-port-close-input! host-port-close-output! host-port-read-subu8vector! host-port-write-subu8vector!))

(export
  +CAPSULE-PACKSTORE-ABI-DIGEST+
  (struct-out thought-capsule-cache)
  (struct-out capsule-packstore-commit-receipt)
  (struct-out capsule-packstore-hydrate-receipt)
  create-thought-capsule-cache
  thought-capsule-cache-put!
  thought-capsule-cache-lookup
  thought-capsule-cache-count
  capsule-packstore-wires-path
  capsule-packstore-make-seal
  commit-thought-capsule-packstore!
  hydrate-thought-capsule-packstore! capsule-packstore-fault-count reset-capsule-packstore-fault-count!)

(def *capsule-packstore-fault-count* (make-atomic-fxbox 0))
(def (capsule-packstore-fault-count) => :fixnum (atomic-fxbox-ref *capsule-packstore-fault-count* (memory-order acquire)))
(def (reset-capsule-packstore-fault-count!) => :void (atomic-fxbox-set! *capsule-packstore-fault-count* 0 (memory-order release)) (void))
(def (%capsule-packstore-record-fault! _e) (atomic-fxbox-fetch-add! *capsule-packstore-fault-count* 1 (memory-order relaxed)) (void))
(def (%capsule-packstore-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *capsule-packstore-fault-count* 1 (memory-order relaxed)) #f)

(def +CAPSULE-PACKSTORE-ABI-DIGEST+ #x00000CA9501E0004)
(def +kclw-magic+ (u8vector 75 67 76 87)) ;; "KCLW"
(def *capsule-tmp-nonce* (make-atomic-fxbox 0))

;; ============================================================================
;; 1. Power-of-Two In-Engine Epistemic Capsule Cache & Receipts
;; ============================================================================

(defstruct thought-capsule-cache
  ((mu             : :t)
   (capacity-slots : :fixnum)
   (policy-epoch   : :fixnum)
   (slots          : :vector)
   (key->slot      : :t)
   (next-evict-idx : :fixnum)
   (hits           : :fixnum)
   (misses         : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#thought-capsule-cache)

(defstruct capsule-packstore-commit-receipt
  ((ok?         : :boolean)
   (generation  : :fixnum)
   (entries     : :fixnum)
   (payload-crc : :fixnum)
   (status      : :symbol))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#capsule-packstore-commit-receipt)

(defstruct capsule-packstore-hydrate-receipt
  ((ok?              : :boolean)
   (generation       : :fixnum)
   (hydrated-count   : :fixnum)
   (l0-warmed-count  : :fixnum)
   (rejected-tamper  : :fixnum)
   (fallback-used?   : :boolean)
   (status           : :symbol))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#capsule-packstore-hydrate-receipt)

;; Normalize `cap` to power-of-two `>= 4` as required by `EpistemicSlabPackStore.`.
(def (%norm-pow2-cap (cap : :fixnum)) => :fixnum
  (:- (let lp ((p 4))
        (if (or (fx>= p cap) (fx>= p 1024)) p (lp (fx* p 2))))
      :fixnum))

(def (%capsule-cache-key (spec-digest-u60 : :integer) (goal-id : :symbol)) => :string
  (string-append (number->string spec-digest-u60 16) ":" (symbol->string goal-id)))

(def (create-thought-capsule-cache (capacity-slots : :fixnum := 16)
                                 (policy-epoch   : :fixnum := 1))
  => thought-capsule-cache
  (let ((c (%norm-pow2-cap capacity-slots)))
    (make-thought-capsule-cache
      (make-completion-fifo-gate 'thought-capsule-cache)
      c policy-epoch (make-vector c #f) (make-hash-table) 0 0 0)))

(def (thought-capsule-cache-count (cache : thought-capsule-cache)) => :fixnum
  (using (c cache :- thought-capsule-cache)
    (:- (with-completion-fifo-gate c.mu
          (let lp ((i 0) (n 0))
            (if (fx>= i c.capacity-slots) n
                (lp (fx+ i 1) (if (vector-ref c.slots i) (fx+ n 1) n)))))
        :fixnum)))

;; Insert a verified `<= 2 KB` Certified Lemma Capsule into the engine cache.
(def (thought-capsule-cache-put!
       (cache       : thought-capsule-cache)
       (cap         : thought-certified-lemma-capsule)
       (target-spec : ascent-think-spec)
       tau-cert-milli: (tau-cert-milli : :integer := +ascent-tau-cert-default-milli+)
       eps-hw-milli:   (eps-hw-milli   : :fixnum  := +tier-c-cross-silicon-eps-milli+)
       hmac-key-u60:   (hmac-key-u60   : :integer := +lemma-capsule-default-hmac-key-u60+))
  => :symbol
  (using ((cc cache :- thought-capsule-cache)
          (cp cap   :- thought-certified-lemma-capsule))
    (let ((vd (verify-thought-lemma-capsule-firewall
                cap target-spec
                target-lineage-epoch: cp.lineage-epoch
                tau-cert-milli: tau-cert-milli
                eps-hw-milli: eps-hw-milli
                hmac-key-u60: hmac-key-u60)))
      (using (v vd :- thought-capsule-verify-verdict)
        (if (not v.admitted?)
          v.reason
          (let ((k (%capsule-cache-key cp.spec-digest-u60 cp.goal-id)))
            (with-completion-fifo-gate cc.mu
              (let* ((existing (hash-get cc.key->slot k))
                     (sidx     (if (fixnum? existing)
                                 existing
                                 (let (( victim cc.next-evict-idx ))
                                   (let ((old (vector-ref cc.slots victim)))
                                     (when (thought-certified-lemma-capsule? old)
                                       (using (o (:- old thought-certified-lemma-capsule)
                                                 :- thought-certified-lemma-capsule)
                                         (hash-remove! cc.key->slot
                                           (%capsule-cache-key o.spec-digest-u60 o.goal-id)))))
                                   (set! cc.next-evict-idx
                                         (fxmodulo (fx+ victim 1) cc.capacity-slots))
                                   victim))))
                (vector-set! cc.slots sidx cap)
                (hash-put! cc.key->slot k sidx)))
            v.tier-c-mode))))))

(def (thought-capsule-cache-lookup
       (cache           : thought-capsule-cache)
       (spec            : ascent-think-spec)
       (goal-id         : :symbol)
       (expected-epoch  : :fixnum := 1))
  (using (cc cache :- thought-capsule-cache)
    (let* ((sdig (compute-ascent-spec-digest-u60 spec))
           (k    (%capsule-cache-key sdig goal-id)))
      (with-completion-fifo-gate cc.mu
        (let* ((sidx (hash-get cc.key->slot k))
               (hit  (and (fixnum? sidx) (vector-ref cc.slots sidx))))
          (if (and (thought-certified-lemma-capsule? hit)
                   (fx= (thought-certified-lemma-capsule-lineage-epoch
                          (:- hit thought-certified-lemma-capsule))
                        expected-epoch))
            (begin
              (set! cc.hits (fx+ cc.hits 1))
              hit)
            (begin
              (set! cc.misses (fx+ cc.misses 1))
              #f)))))))

;; ============================================================================
;; 2. Castagnoli `CRC32C` Wire Sidecar & 4-Tuple Provenance Seal
;; ============================================================================

(def (%fnv60-str (s : :string)) => :fixnum
  (let* ((u8v (string->utf8 s))
         (n   (u8vector-length u8v)))
    (:- (let lp ((i 0) (h 2166136261))
          (if (fx>= i n)
            (mask-sixty-bit h)
            (lp (fx+ i 1)
                (mask-sixty-bit (* (bitwise-xor h (u8vector-ref u8v i)) 16777619)))))
        :fixnum)))

(def (capsule-packstore-wires-path (store-dir : :string) (gen : :fixnum)) => :string
  (string-append store-dir "/capsule_wires_" (number->string gen) ".bin"))

(def (capsule-packstore-make-seal (model-family-id : :string)
                                  (policy-epoch    : :fixnum))
  => epistemic-provenance-seal
  (epistemic-provenance-seal-create
    (%fnv60-str model-family-id)
    (%fnv60-str +thought-graph-projection-digest+)
    +CAPSULE-PACKSTORE-ABI-DIGEST+
    policy-epoch))

;; Serialize a capsule's complete reconstructible envelope as canonical S-expr UTF-8 bytes.
(def (%capsule->envelope-u8 (cap : thought-certified-lemma-capsule)) => :u8vector
  (using (c cap :- thought-certified-lemma-capsule)
    (let* ((mu2-milli (inexact->exact (flround (fl* c.post-softcap-mu2 1000.0))))
           (env (list c.magic c.capsule-version c.source-model-id c.source-silicon-tier
                      c.goal-id c.spec-digest-u60 c.lineage-epoch c.solved-lemmas
                      c.total-risk-milli c.completeness-witness? c.ood-clear?
                      c.min-logit-margin-milli mu2-milli c.reclaimed-dirty-tokens
                      c.ib-upper-bits c.capsule-mac-u60
                      (utf8->string c.serialized-bytes))))
      (string->utf8 (call-with-output-string (lambda (p) (write env p)))))))

(def (%envelope-u8->capsule (u8v : :u8vector))
  (with-catch
    %capsule-packstore-record-fault-false!
    (lambda ()
      (let ((env (call-with-input-string (utf8->string u8v) read)))
        (if (not (and (list? env) (fx= (length env) 17)))
          #f
          (let* ((magic     (list-ref env 0))
                 (ver       (list-ref env 1))
                 (src-mod   (list-ref env 2))
                 (tier      (list-ref env 3))
                 (gid       (list-ref env 4))
                 (sdig      (list-ref env 5))
                 (ep        (list-ref env 6))
                 (lemmas    (list-ref env 7))
                 (risk      (list-ref env 8))
                 (comp?     (list-ref env 9))
                 (ood-ok?   (list-ref env 10))
                 (margin    (list-ref env 11))
                 (mu2-milli (list-ref env 12))
                 (reclaimed (list-ref env 13))
                 (ib-bits   (list-ref env 14))
                 (mac       (list-ref env 15))
                 (wire-str  (list-ref env 16)))
            (if (not (and (symbol? magic) (fixnum? ver) (string? src-mod) (symbol? tier)
                          (symbol? gid) (integer? sdig) (fixnum? ep) (list? lemmas)
                          (integer? risk) (boolean? comp?) (boolean? ood-ok?)
                          (fixnum? margin) (fixnum? mu2-milli) (fixnum? reclaimed)
                          (fixnum? ib-bits) (integer? mac) (string? wire-str)))
              #f
              (make-thought-certified-lemma-capsule
                magic ver src-mod tier gid sdig ep lemmas '()
                risk comp? ood-ok? margin
                (fl/ (exact->inexact mu2-milli) 1000.0)
                reclaimed (string->utf8 wire-str) ib-bits mac))))))))

(def (%encode-wires-sidecar (slot-wire-pairs : :list)) => :u8vector
  (let* ((body-len (let lp ((xs slot-wire-pairs) (acc 0))
                     (if (null? xs) acc
                         (lp (cdr xs)
                             (fx+ acc (fx+ 8 (u8vector-length (:- (cdar xs) :u8vector))))))))
         (tot      (fx+ 8 (fx+ body-len 4)))
         (buf      (make-u8vector tot 0)))
    (subu8vector-move! +kclw-magic+ 0 4 buf 0)
    (u8-put-u32-le! buf 4 (length slot-wire-pairs))
    (let lp ((xs slot-wire-pairs) (off 8))
      (if (null? xs)
        (let ((crc (crc32c-subu8vector buf 0 (fx- tot 4))))
          (u8-put-u32-le! buf (fx- tot 4) crc)
          buf)
        (let* ((sid (:- (caar xs) :fixnum))
               (bs  (:- (cdar xs) :u8vector))
               (bl  (u8vector-length bs)))
          (u8-put-u32-le! buf off sid)
          (u8-put-u32-le! buf (fx+ off 4) bl)
          (when (fx> bl 0) (subu8vector-move! bs 0 bl buf (fx+ off 8)))
          (lp (cdr xs) (fx+ off (fx+ 8 bl))))))))

(def (%decode-wires-sidecar (buf : :u8vector))
  (let ((len (u8vector-length buf)))
    (if (or (fx< len 12)
            (not (fx= (u8vector-ref buf 0) 75))
            (not (fx= (u8vector-ref buf 1) 67))
            (not (fx= (u8vector-ref buf 2) 76))
            (not (fx= (u8vector-ref buf 3) 87)))
      #f
      (let* ((stored-crc (u8-ref-u32-le buf (fx- len 4)))
             (calc-crc   (crc32c-subu8vector buf 0 (fx- len 4))))
        (if (not (fx= stored-crc calc-crc))
          #f
          (let ((cnt (u8-ref-u32-le buf 4))
                (lim (fx- len 4))
                (ht  (make-hash-table-eqv)))
            (let lp ((i 0) (off 8))
              (cond
                ((fx>= i cnt) (if (fx= off lim) ht #f))
                ((fx> (fx+ off 8) lim) #f)
                (else
                 (let ((sid  (u8-ref-u32-le buf off))
                       (blen (u8-ref-u32-le buf (fx+ off 4))))
                   (if (or (fx<= blen 0) (fx> (fx+ off (fx+ 8 blen)) lim))
                     #f
                     (begin
                       (hash-put! ht sid (subu8vector buf (fx+ off 8) (fx+ off (fx+ 8 blen))))
                       (lp (fx+ i 1) (fx+ off (fx+ 8 blen)))))))))))))))

(def (%write-atomic-sidecar! (path : :string) (bytes : :u8vector)) => :boolean
  (let* ((nonce (fx+ 1 (atomic-fxbox-fetch-add! *capsule-tmp-nonce* 1 (memory-order acquire-release))))
         (tmp   (string-append path ".tmp." (number->string (host-process-current-pid)) "." (number->string nonce))))
    (:- (with-catch
          (lambda (_e)
            (with-catch %capsule-packstore-record-fault! (lambda () (when (host-storage-file-exists? tmp) (host-storage-delete-file tmp))))
            #f)
          (lambda ()
            (let ((p (host-storage-open-output-file (list path: tmp create: 'maybe truncate: #t))))
              (dynamic-wind
                void
                (lambda ()
                  (host-port-write-subu8vector! bytes 0 (u8vector-length bytes) p)
                  (force-output p))
                (lambda () (host-port-close-output! p))))
            (host-storage-rename-file tmp path)
            #t))
        :boolean)))

(def (%read-regular-u8 (path : :string))
  (with-catch
    %capsule-packstore-record-fault-false!
    (lambda ()
      (let ((info (host-storage-file-info path #f)))
        (if (not (and (eq? (host-file-info-type info) 'regular)
                      (>= (host-file-info-size info) 12)
                      (<= (host-file-info-size info) 16777216)))
          #f
          (let* ((sz  (host-file-info-size info))
                 (buf (make-u8vector sz 0))
                 (p   (host-storage-open-input-file path)))
            (dynamic-wind
              void
              (lambda ()
                (let ((n (host-port-read-subu8vector! buf 0 sz p)))
                  (and (fx= n sz) buf)))
              (lambda () (host-port-close-input! p)))))))))

;; ============================================================================
;; 3. Crash-Atomic A/B Commit & Dual-Gen Fallback Hydrate + `L0` Warm-Boot
;; ============================================================================

(def (%next-paired-gen (store-dir : :string)) => :fixnum
  (:- (let lp ((g (epistemic-slab-store-next-disk-gen store-dir)))
        (if (or (host-storage-file-exists? (epistemic-slab-pack-path store-dir g))
                (host-storage-file-exists? (capsule-packstore-wires-path store-dir g)))
          (lp (fx+ g 1))
          g))
      :fixnum))

(def (commit-thought-capsule-packstore!
       (store-dir       : :string)
       (cache           : thought-capsule-cache)
       (model-family-id : :string := "Kontinuum-Hybrid-Ascend")
       simulate-crash-stage: (simulate-crash-stage 'none))
  => capsule-packstore-commit-receipt
  (host-storage-create-directory* store-dir)
  (using (cc cache :- thought-capsule-cache)
    (let* ((cap   cc.capacity-slots)
           (words (make-u64vector (fx* cap +words-per-cell+) 0))
           (pairs '())
           (cnt   0))
      (with-completion-fifo-gate cc.mu
        (do ((s 0 (fx+ s 1))) ((fx>= s cap))
          (let ((item (vector-ref cc.slots s)))
            (when (thought-certified-lemma-capsule? item)
              (using (cp (:- item thought-certified-lemma-capsule)
                         :- thought-certified-lemma-capsule)
                (let* ((env-u8  (%capsule->envelope-u8 cp))
                       (env-crc (crc32c-subu8vector env-u8 0 (u8vector-length env-u8)))
                       (base    (fx* s +words-per-cell+)))
                  (u64vector-set! words base         (mask-sixty-bit cp.spec-digest-u60))
                  (u64vector-set! words (fx+ base 1) (mask-sixty-bit cp.lineage-epoch))
                  (u64vector-set! words (fx+ base 2) (mask-sixty-bit cp.total-risk-milli))
                  (u64vector-set! words (fx+ base 3) (mask-sixty-bit (fxmax 0 cp.min-logit-margin-milli)))
                  (u64vector-set! words (fx+ base 4) (mask-sixty-bit (u8vector-length cp.serialized-bytes)))
                  (u64vector-set! words (fx+ base 5) (mask-sixty-bit cp.ib-upper-bits))
                  (u64vector-set! words (fx+ base 6) (mask-sixty-bit env-crc))
                  (u64vector-set! words (fx+ base 7) 1) ;; active marker (< 2^60)
                  (set! pairs (cons (cons s env-u8) pairs))
                  (set! cnt (fx+ cnt 1))))))))
      (let* ((seal     (capsule-packstore-make-seal model-family-id cc.policy-epoch))
             (next-gen (%next-paired-gen store-dir))
             (wpath    (capsule-packstore-wires-path store-dir next-gen))
             (wbytes   (%encode-wires-sidecar (reverse pairs))))
        (if (not (%write-atomic-sidecar! wpath wbytes))
          (make-capsule-packstore-commit-receipt #f next-gen cnt 0 'wires-sidecar-write-failed)
          (let ((res (epistemic-slab-store-commit-raw!
                       store-dir cap words 0 seal simulate-crash-stage next-gen)))
            (make-capsule-packstore-commit-receipt
              (slab-commit-result-committed? res)
              (slab-commit-result-generation res)
              cnt
              (slab-commit-result-payload-crc res)
              (slab-commit-result-stage-halted res))))))))

;; Hydrate from alternating A/B superblocks (`max(A,B)` -> fallback `min(A,B)`),
;; re-verifying every capsule through the 9-gate `verify-thought-lemma-capsule-firewall`
;; against `spec-list` and optionally pre-warming `ShortCircuitEmmu.` `L0 Morphism TLB`!
(def (hydrate-thought-capsule-packstore!
       (store-dir       : :string)
       (cache           : thought-capsule-cache)
       (spec-list       : :list)
       model-family-id: (model-family-id : :string  := "Kontinuum-Hybrid-Ascend")
       tau-cert-milli:  (tau-cert-milli  : :integer := +ascent-tau-cert-default-milli+)
       eps-hw-milli:    (eps-hw-milli    : :fixnum  := +tier-c-cross-silicon-eps-milli+)
       hmac-key-u60:    (hmac-key-u60    : :integer := +lemma-capsule-default-hmac-key-u60+)
       emmu-opt:        (emmu-opt        #f))
  => capsule-packstore-hydrate-receipt
  (using (cc cache :- thought-capsule-cache)
    (let* ((seal     (capsule-packstore-make-seal model-family-id cc.policy-epoch))
           (spec-tbl (let ((ht (make-hash-table)))
                       (for-each (lambda (sp)
                                   (hash-put! ht (compute-ascent-spec-digest-u60
                                                   (:- sp ascent-think-spec)) sp))
                                 spec-list)
                       ht)))
      (let-values (((cands stale-cnt corrupt-cnt)
                    (epistemic-slab-store-hydrate-raw-candidates store-dir seal)))
        (if (null? cands)
          (make-capsule-packstore-hydrate-receipt
            #f 0 0 0 0 (or (fx> stale-cnt 0) (fx> corrupt-cnt 0))
            (cond ((fx> corrupt-cnt 0) 'corrupted)
                  ((fx> stale-cnt 0)   'provenance-drift)
                  (else                'clean-cold-start)))
          (:- (let lp-cand ((rest cands) (cidx 0))
            (if (null? rest)
              (make-capsule-packstore-hydrate-receipt
                #f 0 0 0 0 #t 'all-ab-sidecars-corrupted)
              (let* ((cand   (:- (car rest) slab-raw-hydrate-result))
                     (gen    (slab-raw-hydrate-result-generation cand))
                     (cap    (slab-raw-hydrate-result-capacity-slots cand))
                     (words  (:- (slab-raw-hydrate-result-words cand) :u64vector))
                     (wbytes (%read-regular-u8 (capsule-packstore-wires-path store-dir gen)))
                     (wht    (and (u8vector? wbytes) (%decode-wires-sidecar wbytes))))
                (if (or (not wht) (not (fx= cap cc.capacity-slots)))
                  ;; Newest generation sidecar missing/bit-rotted -> fall back to alternate A/B slot!
                  (lp-cand (cdr rest) (fx+ cidx 1))
                  ;; Verify ALL active slot CRCs against slab words BEFORE installing!
                  (let check-slots ((s 0) (decoded '()) (tamper 0))
                    (if (fx>= s cap)
                      (if (fx> tamper 0)
                        (lp-cand (cdr rest) (fx+ cidx 1))
                        ;; Now run 9-gate firewall on each decoded capsule and warm cache + EMMU L0!
                        (let install ((xs (reverse decoded)) (hyd 0) (l0w 0) (rej 0) (slot-l0 0))
                          (if (null? xs)
                            (let ((fb? (or (fx> cidx 0)
                                           (slab-raw-hydrate-result-fallback-used? cand))))
                              (make-capsule-packstore-hydrate-receipt
                                #t gen hyd l0w rej fb?
                                (if fb? 'hydrated-ab-fallback 'hydrated)))
                            (let* ((cp  (:- (car xs) thought-certified-lemma-capsule))
                                   (sp  (hash-get spec-tbl
                                          (thought-certified-lemma-capsule-spec-digest-u60 cp))))
                              (if (not sp)
                                (install (cdr xs) hyd l0w (fx+ rej 1) slot-l0)
                                (let ((mode (thought-capsule-cache-put!
                                              cache cp (:- sp ascent-think-spec)
                                              tau-cert-milli: tau-cert-milli
                                              eps-hw-milli: eps-hw-milli
                                              hmac-key-u60: hmac-key-u60)))
                                  (if (not (or (eq? mode 'zero-re-reasoning-admitted)
                                               (eq? mode 'tie-reanchor-audit-required)))
                                    (install (cdr xs) hyd l0w (fx+ rej 1) slot-l0)
                                    (let ((warm-ok?
                                            (and emmu-opt
                                                 (eq? mode 'zero-re-reasoning-admitted)
                                                 (using (c cp :- thought-certified-lemma-capsule)
                                                   (let ((rep (make-ascent-conformal-report
                                                                #f #t c.total-risk-milli 0
                                                                c.total-risk-milli 0
                                                                (list c.goal-id) '())))
                                                     (thought-l0-graduation-outcome-graduated-l0?
                                                       (promote-certified-thought-to-emmu-l0!
                                                         emmu-opt slot-l0
                                                         (make-eva (fx+ 4096 slot-l0)
                                                                   13 7 #b1111
                                                                   (u64vector 1 2 3 4) 2 #f)
                                                         (lambda (ctx)
                                                           (cons 'warm-packstore-l0 ctx))
                                                         rep c.lineage-epoch c.lineage-epoch
                                                         tau-cert-milli: tau-cert-milli)))))))
                                      (install (cdr xs)
                                               (fx+ hyd 1)
                                               (if warm-ok? (fx+ l0w 1) l0w)
                                               rej
                                               (fx+ slot-l0 1))))))))))
                      (let* ((base (fx* s +words-per-cell+))
                             (act  (u64vector-ref words (fx+ base 7))))
                        (if (fx= act 0)
                          (check-slots (fx+ s 1) decoded tamper)
                          (let* ((exp-crc (u64vector-ref words (fx+ base 6)))
                                 (eu8     (hash-get wht s))
                                 (cp      (and (u8vector? eu8)
                                               (fx= exp-crc
                                                    (crc32c-subu8vector eu8 0 (u8vector-length eu8)))
                                               (%envelope-u8->capsule eu8))))
                            (if (not cp)
                              (check-slots (fx+ s 1) decoded (fx+ tamper 1))
                              (check-slots (fx+ s 1) (cons cp decoded) tamper)))))))))))
              capsule-packstore-hydrate-receipt))))))
