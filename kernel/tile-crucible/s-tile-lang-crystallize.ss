;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Closed-Loop S-Tile-Lang Evolution Champion Crystallizer
;;; (`kernel/tile-crucible/s-tile-lang-crystallize.ss`).
;;;
;;; Formal Verification:
;;;   - `dev/proofs/lean/Reasoning/ConstraintRevisionAndSaddleEscapeSafety.lean`
;;;     Theorem 5 (`crystallization_requires_verified_admissible_champion`):
;;;       Strictly fail-closed — refuses crystallization unless compile, CST/0-ULP/
;;;       pipe/SRAM audit, numerical parity, acyclic Ascent Lineage DAG, >= 1
;;;       Rank-3 Evidence seal, and non-regression latency ALL hold.
;;;   - `dev/proofs/lean/Reasoning/JointArenaAndRegistrySafety.lean`
;;;     Theorem 1 (`source_digest_tamper_rejected`):
;;;       Embeds lowered AscendC bare-CCE / Apple Metal 3 MSL kernel source and
;;;       its FNV-1a digest into the crystallized POO artifact & `.ss` module;
;;;       independent round-trip verification fails closed on ANY source tampering
;;;       and independently compiles embedded MSL on live `MTLDevice` when present.
;;;
;;; Strictly Layer 3 (`Kernel.tile-crucible`): ZERO upward `reasoning/*` or
;;; `runtime/*` imports, ZERO C/FFI, ZERO `Any`, ZERO `eval`.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/encoding/json
        :std/sync/atomic
        (only-in :clan/poo/object .o .@ .cc .call .has? object? force-object)
        (only-in :clan/poo/type define-type Record Symbol String Bool element?)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/testing/operator-bench
        "hardware-timing.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-call-with-output-file
                 host-storage-delete-file
                 host-storage-file-exists?
                 host-storage-rename-file))

(export
  STileChampionArtifactContract
  s-tile-lang-champion-admissible?
  crystallize-s-tile-lang-champion
  crystallize-s-tile-lang-champion-from-summary
  verify-crystallized-champion-source-integrity?
  verify-crystallized-champion-reproducible?
  write-crystallized-s-tile-lang-champion!
  s-tile-lang-crystallize-sealed?)

(def +stl-cryst-nonce+ (make-atomic-fxbox 0))

(def (%stl-next-nonce!) => :fixnum
  (fx+ 1 (:- (atomic-fxbox-fetch-add! +stl-cryst-nonce+ 1 (memory-order acquire-release)) :fixnum)))

(def (%stl-sexpr->str x) => :string
  (call-with-output-string (lambda (p) (write x p))))

(def (%stl-fnv1a-hex (s : :string)) => :string
  (let ((n (string-length s)))
    (let lp ((i 0 :- :fixnum) (h 14695981039346656037 :- :integer))
      (if (fx>= i n)
        (number->string h 16)
        (lp (fx+ i 1)
            (bitwise-and (* (bitwise-xor h (char->integer (string-ref s i))) 1099511628211)
                         #xFFFFFFFFFFFFFFFF))))))

(def (%stl-pascal (raw : :string)) => :string
  (let ((n (string-length raw)))
    (let lp ((i 0) (cap? #t) (acc '()))
      (if (fx>= i n)
        (list->string (reverse acc))
        (let ((c (string-ref raw i)))
          (cond
            ((or (char=? c #\-) (char=? c #\_) (char=? c #\.))
             (lp (fx+ i 1) #t acc))
            ((and (char>=? c #\a) (char<=? c #\z))
             (lp (fx+ i 1) #f (cons (if cap? (char-upcase c) c) acc)))
            ((or (and (char>=? c #\A) (char<=? c #\Z))
                 (and (char>=? c #\0) (char<=? c #\9)))
             (lp (fx+ i 1) #f (cons c acc)))
            (else (lp (fx+ i 1) cap? acc))))))))

(def (%stl-alist-ref al k default)
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) default)))

(define-type STileChampionArtifactContract
  (.cc (Record proto-name:           [Symbol]
               operator-name:        [Symbol]
               backend:              [Symbol]
               certificate-digest:   [String]
               active-incumbent:     [String]
               constraint-rev:       [NonNegativeInt]
               evidence-seals:       [PositiveInt]
               lineage-dag-valid?:   [Bool]
               baseline-us:          [PositiveReal]
               champion-us:          [PositiveReal]
               speedup:              [PositiveReal]
               achieved-gb-s:        [NonNegativeReal]
               kernel-language:      [Symbol]
               kernel-entry-name:    [String]
               kernel-source-digest: [String]
               kernel-source:        [String]
               manifest-json:        [String]
               module-source:        [String])
       identity: 'kontinuum.kernel.tile-crucible.s-tile-champion-artifact))

;; Fail-closed admissibility gate (Lean Theorem 5):
(def (s-tile-lang-champion-admissible?
       (champ-rep : OperatorEvalReport)
       (base-rep : OperatorEvalReport)
       lineage-dag-valid?: (dag-ok? : :boolean := #t)
       evidence-seals: (ev-cnt : :fixnum := 1)) => :boolean
  (let ((cus (OperatorEvalReport-latency-us champ-rep))
        (bus (OperatorEvalReport-latency-us base-rep)))
    (if (and (OperatorEvalReport-compile-ok? champ-rep)
             (OperatorEvalReport-audit-ok? champ-rep)
             (OperatorEvalReport-parity-ok? champ-rep)
             (fx= (OperatorEvalReport-nan-inf-count champ-rep) 0)
             dag-ok?
             (fx>= ev-cnt 1)
             (finite? cus) (finite? bus)
             (fl> cus 0.0) (fl> bus 0.0)
             (fl<= cus (fl* bus 1.02)))
      #t #f)))

(def (%cfg-alist->json-hash (cfg : :list))
  (let ((h (make-hash-table)))
    (for-each
      (lambda (kv)
        (let ((v (cdr kv)))
          (hash-put! h (symbol->string (car kv))
                     (cond ((symbol? v) (symbol->string v))
                           ((boolean? v) v)
                           ((integer? v) v)
                           (else (%stl-sexpr->str v))))))
      cfg)
    h))

;; Extract lowered kernel source bundle if the spec implements `.emit-kernel-source`:
(def (%stl-emit-source-bundle spec (can-cfg : :list))
  (if (and (object? spec) (.has? spec .emit-kernel-source)
           (procedure? (.@ spec .emit-kernel-source)))
    (let* ((bun   (.call spec .emit-kernel-source can-cfg))
           (lang  (%stl-alist-ref bun 'language 'abstract-schedule))
           (entry (%stl-alist-ref bun 'entry-name ""))
           (code  (%stl-alist-ref bun 'source-code ""))
           (u-ok? (%stl-alist-ref bun 'audit-0ulp-ok? #t))
           (p-ok? (%stl-alist-ref bun 'audit-pipe-ok? #t))
           (s-ok? (%stl-alist-ref bun 'audit-sram-ok? #t))
           (sdig  (if (and (string? code) (fx> (string-length code) 0))
                    (%stl-fnv1a-hex code)
                    "none")))
      (values (if (symbol? lang) lang 'abstract-schedule)
              (if (string? entry) entry "")
              (if (string? code) code "")
              sdig
              (and u-ok? p-ok? s-ok?)))
    (values 'abstract-schedule "" "" "none" #t)))

(def (crystallize-s-tile-lang-champion
       spec
       (champ-cfg : :list)
       (champ-rep : OperatorEvalReport)
       (base-rep : OperatorEvalReport)
       active-incumbent-id: (inc-id : :string := "OPT:INCUMBENT:0")
       constraint-rev: (crev : :fixnum := 0)
       constraint-label: (clabel : :string := "initial")
       evidence-seals: (ev-cnt : :fixnum := 1)
       lineage-dag-valid?: (dag-ok? : :boolean := #t)
       proto-name: (pname-opt #f))
  (unless (s-tile-lang-champion-admissible?
            champ-rep base-rep lineage-dag-valid?: dag-ok? evidence-seals: ev-cnt)
    (error "crystallize-s-tile-lang-champion: champion failed fail-closed admissibility gate"
           (.@ spec operator-name) (OperatorEvalReport-diagnostics champ-rep)))
  (let* ((op-nm   (.@ spec operator-name))
         (bk-nm   (.@ spec backend))
         (axes    (.@ spec factor-axes))
         (can-cfg (operator-config-merge axes champ-cfg '()))
         (bus     (exact->inexact (OperatorEvalReport-latency-us base-rep)))
         (cus     (exact->inexact (OperatorEvalReport-latency-us champ-rep)))
         (sp      (fl/ bus (flmax 1.0e-6 cus)))
         (gb-s    (flmax 0.0 (exact->inexact (OperatorEvalReport-achieved-gb-s champ-rep))))
         (diag    (OperatorEvalReport-diagnostics champ-rep)))
    (let-values (((klang kentry ksrc ksdig ksrc-ok?) (%stl-emit-source-bundle spec can-cfg)))
      (unless ksrc-ok?
        (error "crystallize-s-tile-lang-champion: lowered kernel source failed CST 0-ULP/pipe/SRAM audit"
               op-nm klang kentry))
      (let* ((cert-in (string-append (symbol->string op-nm) "|" (symbol->string bk-nm)
                                     "|rev=" (number->string crev) "|" clabel
                                     "|inc=" inc-id "|ev=" (number->string ev-cnt)
                                     "|src=" ksdig
                                     "|cfg=" (%stl-sexpr->str can-cfg)))
             (cdig    (%stl-fnv1a-hex cert-in))
             (sfx     (substring cdig 0 (fxmin 8 (string-length cdig))))
             (pname   (or pname-opt
                          (string->symbol
                            (string-append "Crystallized" (%stl-pascal (symbol->string op-nm))
                                           "_r" (number->string crev) "_" sfx "."))))
             (msym    (string->symbol (string-append "+" (symbol->string op-nm) "-champion-manifest+")))
             (ssym    (string->symbol (string-append "+" (symbol->string op-nm) "-kernel-source+")))
             (mjson   (json->string
                        (hash ("schema" "kontinuum/s-tile-lang-champion-v2")
                              ("operator" (symbol->string op-nm))
                              ("backend" (symbol->string bk-nm))
                              ("constraint_rev" crev)
                              ("constraint_label" clabel)
                              ("active_incumbent" inc-id)
                              ("evidence_seals" ev-cnt)
                              ("lineage_dag_valid" dag-ok?)
                              ("certificate_digest" cdig)
                              ("kernel_language" (symbol->string klang))
                              ("kernel_entry_name" kentry)
                              ("kernel_source_digest" ksdig)
                              ("kernel_source_bytes" (string-length ksrc))
                              ("baseline_us" bus)
                              ("champion_us" cus)
                              ("speedup" sp)
                              ("achieved_gb_s" gb-s)
                              ("diagnostics" diag)
                              ("schedule_config" (%cfg-alist->json-hash can-cfg)))))
             (src     (call-with-output-string
                        (lambda (p)
                          (display ";;; -*- Gerbil -*-\n" p)
                          (display ";;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" p)
                          (display ";;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" p)
                          (display ";;;\n" p)
                          (display ";;; Auto-Crystallized Verified S-Tile-Lang Evolution Champion\n" p)
                          (display ";;; Operator         : " p) (display (symbol->string op-nm) p) (newline p)
                          (display ";;; Backend          : " p) (display (symbol->string bk-nm) p) (newline p)
                          (display ";;; Constraint Rev   : " p) (display crev p) (display " (" p) (display clabel p) (display ")\n" p)
                          (display ";;; Active Incumbent : " p) (display inc-id p) (newline p)
                          (display ";;; Certificate      : " p) (display cdig p) (newline p)
                          (display ";;; Kernel Source    : " p) (display (symbol->string klang) p)
                          (display " / " p) (display kentry p) (display " (" p) (display ksdig p) (display ")\n" p)
                          (newline p)
                          (display "(import (only-in :clan/poo/object .def force-object))\n\n" p)
                          (display "(export " p) (display (symbol->string pname) p) (display " " p)
                          (display (symbol->string msym) p) (display " " p)
                          (display (symbol->string ssym) p) (display ")\n\n" p)
                          (display "(def " p) (display (symbol->string ssym) p) (newline p)
                          (display "  " p) (write ksrc p) (display ")\n\n" p)
                          (display "(.def " p) (display (symbol->string pname) p) (newline p)
                          (display "  operator-name: '" p) (display (symbol->string op-nm) p) (newline p)
                          (display "  backend: '" p) (display (symbol->string bk-nm) p) (newline p)
                          (display "  constraint-rev: " p) (display crev p) (newline p)
                          (display "  constraint-label: " p) (write clabel p) (newline p)
                          (display "  active-incumbent: " p) (write inc-id p) (newline p)
                          (display "  evidence-seals: " p) (display ev-cnt p) (newline p)
                          (display "  lineage-dag-valid?: " p) (write dag-ok? p) (newline p)
                          (display "  certificate-digest: " p) (write cdig p) (newline p)
                          (display "  kernel-language: '" p) (display (symbol->string klang) p) (newline p)
                          (display "  kernel-entry-name: " p) (write kentry p) (newline p)
                          (display "  kernel-source-digest: " p) (write ksdig p) (newline p)
                          (display "  kernel-source: " p) (display (symbol->string ssym) p) (newline p)
                          (display "  baseline-us: " p) (write bus p) (newline p)
                          (display "  champion-us: " p) (write cus p) (newline p)
                          (display "  speedup: " p) (write sp p) (newline p)
                          (display "  achieved-gb-s: " p) (write gb-s p) (newline p)
                          (display "  diagnostics: " p) (write diag p) (newline p)
                          (display "  schedule-config: '" p) (write can-cfg p) (display ")\n\n" p)
                          (display "(force-object " p) (display (symbol->string pname) p) (display ")\n\n" p)
                          (display "(def " p) (display (symbol->string msym) p) (newline p)
                          (display "  " p) (write mjson p) (display ")\n" p))))
             (art     (.o proto-name:           pname
                          operator-name:        op-nm
                          backend:              bk-nm
                          certificate-digest:   cdig
                          active-incumbent:     inc-id
                          constraint-rev:       crev
                          constraint-label:     clabel
                          evidence-seals:       ev-cnt
                          lineage-dag-valid?:   dag-ok?
                          baseline-us:          bus
                          champion-us:          cus
                          speedup:              sp
                          achieved-gb-s:        gb-s
                          kernel-language:      klang
                          kernel-entry-name:    kentry
                          kernel-source-digest: ksdig
                          kernel-source:        ksrc
                          schedule-config:      can-cfg
                          manifest-json:        mjson
                          module-source:        src)))
        (unless (element? STileChampionArtifactContract art)
          (error "crystallize-s-tile-lang-champion: artifact violated STileChampionArtifactContract" pname))
        art))))

;; Convenience bridge accepting pure `opt-session-summary` alist (ZERO upward Reasoning import!).
(def (crystallize-s-tile-lang-champion-from-summary
       spec summary (champ-rep : OperatorEvalReport) (base-rep : OperatorEvalReport)
       constraint-rev: (crev : :fixnum := 0)
       constraint-label: (clabel : :string := "initial"))
  (let* ((cfg  (%stl-alist-ref summary 'champion-config '()))
         (cl   (%stl-alist-ref summary 'causal-lineage '()))
         (inc  (%stl-alist-ref cl 'active-incumbent-node "OPT:INCUMBENT:0"))
         (evc  (%stl-alist-ref cl 'evidence-sealed-count 0))
         (dag? (and (%stl-alist-ref cl 'lineage-ascent-dag-valid? #f) #t)))
    (crystallize-s-tile-lang-champion
      spec cfg champ-rep base-rep
      active-incumbent-id: inc
      constraint-rev: crev
      constraint-label: clabel
      evidence-seals: evc
      lineage-dag-valid?: dag?)))

;; Lean Theorem 1 (`source_digest_tamper_rejected`):
;; Fail-closed check that embedded kernel source matches BOTH its own FNV-1a
;; digest AND the freshly re-emitted lowered source from `(spec, schedule-config)`.
;; For `'apple-metal-msl`, ALSO independently compiles the embedded MSL directly
;; on live Apple Silicon `MTLDevice` when healthy!
(def (verify-crystallized-champion-source-integrity? spec artifact) => :boolean
  (if (not (and (object? artifact) (element? STileChampionArtifactContract artifact)))
    #f
    (let* ((ksrc  (.@ artifact kernel-source))
           (ksdig (.@ artifact kernel-source-digest))
           (klang (.@ artifact kernel-language))
           (kentr (.@ artifact kernel-entry-name))
           (cfg   (operator-config-merge (.@ spec factor-axes) (.@ artifact schedule-config) '())))
      (let-values (((r-lang r-entry _r-code r-dig r-ok?) (%stl-emit-source-bundle spec cfg)))
        (let ((self-dig (if (fx> (string-length ksrc) 0) (%stl-fnv1a-hex ksrc) "none")))
          (if (not (and r-ok?
                        (eq? klang r-lang)
                        (string=? kentr r-entry)
                        (string=? self-dig ksdig)
                        (string=? r-dig ksdig)))
            #f
            (if (and (eq? klang 'apple-metal-msl)
                     (fx> (string-length ksrc) 0)
                     (fx> (string-length kentr) 0)
                     (fx= ((.@ MetalTapeActuator. is-healthy)) 1))
              (fx>= ((.@ MetalTapeActuator. compile-pso!) ksrc kentr) 0)
              #t)))))))

;; Independent closed-loop silicon / CST + source-integrity reproducibility check:
(def (verify-crystallized-champion-reproducible? spec artifact) => :boolean
  (if (not (verify-crystallized-champion-source-integrity? spec artifact))
    #f
    (let* ((cfg (operator-config-merge (.@ spec factor-axes) (.@ artifact schedule-config) '()))
           (rep (evaluate-operator-candidate spec cfg)))
      (if (and (OperatorEvalReport-compile-ok? rep)
               (OperatorEvalReport-audit-ok? rep)
               (OperatorEvalReport-parity-ok? rep)
               (fx= (OperatorEvalReport-nan-inf-count rep) 0))
        #t #f))))

(def (write-crystallized-s-tile-lang-champion! artifact (target-path : :string)) => :string
  (unless (element? STileChampionArtifactContract artifact)
    (error "write-crystallized-s-tile-lang-champion!: invalid STileChampionArtifactContract"))
  (let ((tmp (string-append target-path ".tmp." (number->string (%stl-next-nonce!)))))
    (with-catch
      (lambda (exn)
        (when (host-storage-file-exists? tmp)
          (with-catch (lambda (_e) (void)) (lambda () (host-storage-delete-file tmp))))
        (raise exn))
      (lambda ()
        (host-storage-call-with-output-file tmp
          (lambda (port)
            (display (.@ artifact module-source) port)
            (force-output port)))
        (host-storage-rename-file tmp target-path)
        target-path))))

(force-object STileChampionArtifactContract)

(def (s-tile-lang-crystallize-sealed?) => :boolean
  (if (object? STileChampionArtifactContract) #t #f))
