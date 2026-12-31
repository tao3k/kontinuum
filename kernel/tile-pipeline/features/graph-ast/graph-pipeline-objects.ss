;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; True POO Kernel-Pipeline Prototype Hierarchy & JSON-Profile Registry
;;; (`kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects.ss`).
;;;
;;; 100% Pure Homoiconic `compiler/abi/c-ast.ss` CST Composition (ZERO `string-append`,
;;; ZERO raw MSL strings, ZERO hardcoded device-specific Scheme prototypes!):
;;;   1. 3-in-1 unified `json-proto` decoder (`./profiles/default.json` + delta profiles)
;;;   2. POO prototype method inheritance (`.emit-base-unit`, `.emit-batch-unit`,
;;;      `.emit-base-msl`, `.emit-batch-msl`, `.stage-libraries!`, `.stage-amx!`,
;;;      `.stage-all!`) validated by `c-tree-validate!` before unparsing via `c-tree->string`
;;;   3. Declarative JSON profile registry (`resolve-graph-pipeline-profile`,
;;;      `active-graph-pipeline-profile`, `register-graph-pipeline-json-file!`,
;;;      `graph-pipeline-override`) so hardware/tuning profiles live in JSON data,
;;;      not hardcoded Scheme symbols!

(import :std/sync/atomic
        :std/sync/concurrent
        (only-in :clan/poo/object .def .@ .call .+ force-object)
        (only-in :clan/poo/type define-type Record String Bool List validate)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-base-quant
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-base-ops
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-batch-algebra
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-moe-algebra
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-hc-ssm-algebra
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
        "graph-pipeline-kmsl-cache.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-file-exists?))

(export
  GraphKernelPipelineContract
  GraphKernelPipelineBase.
  register-graph-pipeline-profile!
  register-graph-pipeline-json-file!
  registered-graph-pipeline-profiles
  resolve-graph-pipeline-profile
  active-graph-pipeline-profile
  graph-pipeline-override
  kmsl-generator-tracked-files
  kmsl-required-base-symbols
  kmsl-required-batch-symbols
  kmsl-payload-missing-symbols
  kmsl-symbol-seal-admissible?
  kmsl-symbol-reject-count)

(def +msl-lib-slot-base+     0)
(def +msl-lib-slot-batch+    1)
(def +amx-slot-qmm-large+    0)
(def +amx-slot-lmhead-large+ 2)
(def +amx-slot-qmm-small+    5)
(def +amx-slot-lmhead-small+ 6)

(define-type GraphKernelPipelineContract
  (Record
   name:              [String]
   target-id:         [String]
   amx-bm-small:      [Integer]
   amx-bm-large:      [Integer]
   moe-csmall-cutoff: [Integer]
   moe-amx-bm:        [Integer]
   hc-down-bn:        [Integer]
   gdn-mode:          [String]
   amx-qsyms:         [(List String)]
   enable-small-tile: [Bool]))

(def GraphPipelineDefaultJson
  (let ((p (json-proto GraphKernelPipelineContract "../../profiles/default.json")))
    (force-object p)
    p))

(def +poo-staged-lib-cache+ (make-concurrent-table 16 equal? equal?-hash))
(def +poo-staged-amx-cache+ (make-concurrent-table 32 equal? equal?-hash))
(def +poo-msl-source-cache+ (make-concurrent-table 16 equal? equal?-hash))

(.def (GraphKernelPipelineBase. self [GraphPipelineDefaultJson])
  .pipeline-key:
   (lambda ()
     (validate GraphKernelPipelineContract self)
     (list (.@ self target-id)
           (.@ self amx-bm-small)
           (.@ self amx-bm-large)
           (.@ self moe-csmall-cutoff)
           (.@ self moe-amx-bm)
           (.@ self hc-down-bn)
           (.@ self gdn-mode)
           (.@ self enable-small-tile)))

  .emit-base-unit:
   (lambda ()
     (let ((u (sexpr->c-tree
                (cons 'msl-unit
                      (append (emit-graph-quant-helpers-ast)
                              (emit-graph-base-gemv-ast)
                              (emit-graph-base-ops-ast)
                              (emit-graph-base-ssm-ast)))
                #f)))
       (c-tree-validate! u)
       u))

  .emit-batch-unit:
   (lambda ()
     (let ((u (sexpr->c-tree
                (cons 'msl-unit
                      (append (emit-graph-quant-helpers-ast)
                              (emit-graph-batch-core-ast)
                              (emit-graph-moe-ast (.@ self moe-csmall-cutoff)
                                                  (.@ self moe-amx-bm))
                              (emit-graph-hc-ssm-ast (.@ self hc-down-bn)
                                                     (.@ self gdn-mode))))
                #f)))
       (c-tree-validate! u)
       u))

  .emit-base-msl:
   (lambda ()
     (or (concurrent-table-ref +poo-msl-source-cache+ 'base #f)
         (let ((s (or (%kmsl-try-load 'base 'base)
                      (let ((gen (c-tree->string (.call self .emit-base-unit))))
                        (%kmsl-save! 'base 'base gen)
                        gen))))
           (concurrent-table-set! +poo-msl-source-cache+ 'base s)
           s)))

  .emit-batch-msl:
   (lambda ()
     (let* ((pkey (.call self .pipeline-key))
            (k    (cons 'batch pkey)))
       (or (concurrent-table-ref +poo-msl-source-cache+ k #f)
           (let ((s (or (%kmsl-try-load 'batch pkey)
                        (let ((gen (c-tree->string (.call self .emit-batch-unit))))
                          (%kmsl-save! 'batch pkey gen)
                          gen))))
             (concurrent-table-set! +poo-msl-source-cache+ k s)
             s))))

  .amx-slot-matrix:
   (lambda ()
     (let ((bm-lg (.@ self amx-bm-large))
           (bm-sm (.@ self amx-bm-small)))
       (append
         (list (list +amx-slot-qmm-large+    compose-graph-amx-qmm    bm-lg)
               (list +amx-slot-lmhead-large+ compose-graph-amx-lmhead bm-lg))
         (if (.@ self enable-small-tile)
           (list (list +amx-slot-qmm-small+    compose-graph-amx-qmm    bm-sm)
                 (list +amx-slot-lmhead-small+ compose-graph-amx-lmhead bm-sm))
           '()))))

  .stage-libraries!:
   (lambda (graph (force? #f))
     (let ((k0 (cons graph (cons 'base 'base)))
           (k1 (cons graph (cons 'batch (.call self .pipeline-key)))))
       (when (or force? (not (concurrent-table-ref +poo-staged-lib-cache+ k0 #f)))
         (let ((rc0 (%invoke-gpu-prog-load-library! graph +msl-lib-slot-base+ (.call self .emit-base-msl))))
           (unless (= rc0 0)
             (error "GraphKernelPipelineBase..stage-libraries!: base library failed" rc0))
           (concurrent-table-set! +poo-staged-lib-cache+ k0 #t)))
       (when (or force? (not (concurrent-table-ref +poo-staged-lib-cache+ k1 #f)))
         (let ((rc1 (%invoke-gpu-prog-load-library! graph +msl-lib-slot-batch+ (.call self .emit-batch-msl))))
           (unless (= rc1 0)
             (error "GraphKernelPipelineBase..stage-libraries!: batch library failed" rc1))
           (concurrent-table-set! +poo-staged-lib-cache+ k1 #t)))
       #t))

  .stage-amx!:
   (lambda (graph (only-dtypes #f))
     (let ((tgt-sym   (string->symbol (.@ self target-id)))
           (qsyms     (map string->symbol (.@ self amx-qsyms)))
           (matrix    (.call self .amx-slot-matrix))
           (installed 0))
       (for-each
         (lambda (qsym)
           (let ((tt (graph-quant-sym->ggml-type qsym)))
             (when (or (not only-dtypes) (memv tt only-dtypes))
               (for-each
                 (lambda (entry)
                   (let* ((slot (car entry))
                          (fn   (cadr entry))
                          (bm   (caddr entry))
                          (key  (list graph slot tt tgt-sym bm)))
                     (unless (concurrent-table-ref +poo-staged-amx-cache+ key #f)
                       (let* ((k  (fn qsym bm tgt-sym))
                              (rc (%invoke-gpu-prog-register-amx-pso!
                                    graph slot tt
                                    (staged-msl-kernel-msl-source k)
                                    (staged-msl-kernel-fn-name k))))
                         (when (= rc 0)
                           (concurrent-table-set! +poo-staged-amx-cache+ key (staged-msl-kernel-digest-hex k))
                           (set! installed (+ installed 1)))))))
                 matrix))))
         qsyms)
       installed))

  .stage-all!:
   (lambda (graph (force? #f) (only-dtypes #f))
     (.call self .stage-libraries! graph force?)
     (.call self .stage-amx! graph only-dtypes)))

;; -------------------------------------------------------------------------
;; Declarative Wait-Free CAS COW JSON Profile Registry
;; -------------------------------------------------------------------------
(def +graph-pipeline-profile-registry-box+ (make-atomic-box (make-hash-table)))

(def (register-graph-pipeline-profile! proto)
  (validate GraphKernelPipelineContract proto)
  (force-object proto)
  (let ((pname (.@ proto name)))
    (let retry ()
      (let* ((cur (atomic-box-ref +graph-pipeline-profile-registry-box+ (memory-order acquire)))
             (nxt (hash-copy cur)))
        (hash-put! nxt pname proto)
        (if (eq? (atomic-box-compare-and-swap! +graph-pipeline-profile-registry-box+ cur nxt
                                               (memory-order acquire-release))
                 cur)
          proto
          (retry))))))

(def (register-graph-pipeline-json-file! json-path (base-proto GraphKernelPipelineBase.) (dir "."))
  (let* ((layer (json-proto-at GraphKernelPipelineContract json-path dir))
         (proto (.+ base-proto layer)))
    (register-graph-pipeline-profile! proto)))

(def (registered-graph-pipeline-profiles)
  (hash-keys (atomic-box-ref +graph-pipeline-profile-registry-box+ (memory-order acquire))))

(def (graph-pipeline-override (base-proto : :t) (json-str : :string))
  (let ((proto (.+ base-proto (json-proto-text GraphKernelPipelineContract json-str))))
    (force-object proto)
    proto))

;; Built-in capability-driven delta JSON profiles (zero numeric device names in filenames or code!)
(register-graph-pipeline-profile! GraphKernelPipelineBase.)
(register-graph-pipeline-profile!
  (.+ GraphKernelPipelineBase. (json-proto GraphKernelPipelineContract "../../profiles/dense-amx.json")))
(register-graph-pipeline-profile!
  (.+ GraphKernelPipelineBase. (json-proto GraphKernelPipelineContract "../../profiles/recurrent-ssm.json")))

(def (resolve-graph-pipeline-profile name-or-path)
  (cond
   ((or (not name-or-path) (string=? name-or-path "") (string=? name-or-path "default"))
    GraphKernelPipelineBase.)
   ((hash-get (atomic-box-ref +graph-pipeline-profile-registry-box+ (memory-order acquire))
              name-or-path) => values)
   ((host-storage-file-exists? name-or-path)
    (register-graph-pipeline-json-file! name-or-path GraphKernelPipelineBase. "."))
   (else
    (error "resolve-graph-pipeline-profile: unknown profile or missing JSON file"
           name-or-path (registered-graph-pipeline-profiles)))))

;; Declarative active pipeline profile parameter (defaults to `GraphKernelPipelineBase.`).
(def *active-graph-pipeline-profile*
  (make-parameter #f))

(def (active-graph-pipeline-profile)
  (let ((p (*active-graph-pipeline-profile*)))
    (cond
     ((not p) GraphKernelPipelineBase.)
     ((string? p) (resolve-graph-pipeline-profile p))
     (else p))))
