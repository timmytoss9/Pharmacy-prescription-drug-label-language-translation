;; Pharmacy Prescription Drug Label Translation Coordinator
;; Manages multilingual prescription labels, translation verification, and patient safety

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-not-verified (err u104))
(define-constant err-invalid-status (err u105))

;; Translation status constants
(define-constant status-pending u1)
(define-constant status-verified u2)
(define-constant status-rejected u3)

;; Data Variables
(define-data-var prescription-id-nonce uint u0)
(define-data-var translator-id-nonce uint u0)
(define-data-var translation-request-nonce uint u0)
(define-data-var error-report-nonce uint u0)

;; Data Maps
(define-map prescriptions
    { prescription-id: uint }
    {
        pharmacy: principal,
        medication-name: (string-ascii 100),
        original-text: (string-utf8 500),
        original-language: (string-ascii 20),
        created-date: uint,
        active: bool
    }
)

(define-map translations
    { prescription-id: uint, language-code: (string-ascii 20) }
    {
        translated-text: (string-utf8 500),
        translator-id: uint,
        submission-date: uint,
        verification-date: (optional uint),
        verified-by: (optional principal),
        status: uint
    }
)

(define-map translators
    { translator-id: uint }
    {
        translator: principal,
        name: (string-ascii 100),
        languages: (string-ascii 200),
        certification: (string-ascii 100),
        registration-date: uint,
        active: bool
    }
)

(define-map patient-language-preferences
    { patient: principal }
    {
        preferred-language: (string-ascii 20),
        assessment-date: uint,
        comprehension-level: uint
    }
)

(define-map translation-requests
    { request-id: uint }
    {
        prescription-id: uint,
        target-language: (string-ascii 20),
        requester: principal,
        request-date: uint,
        assigned-translator: (optional uint),
        completed: bool
    }
)

(define-map comprehension-assessments
    { prescription-id: uint, patient: principal }
    {
        assessment-date: uint,
        understood: bool,
        pharmacist: principal,
        notes: (string-ascii 200)
    }
)

(define-map error-reports
    { error-id: uint }
    {
        prescription-id: uint,
        language: (string-ascii 20),
        error-type: (string-ascii 100),
        description: (string-ascii 300),
        reporter: principal,
        report-date: uint
    }
)

(define-map translator-principal-map
    { translator: principal }
    { translator-id: uint }
)

;; Authorization checks
(define-read-only (is-contract-owner)
    (is-eq tx-sender contract-owner)
)

;; Register a new prescription with original label
(define-public (register-prescription 
    (medication-name (string-ascii 100))
    (original-text (string-utf8 500))
    (original-language (string-ascii 20)))
    (let
        (
            (new-id (+ (var-get prescription-id-nonce) u1))
        )
        (map-set prescriptions
            { prescription-id: new-id }
            {
                pharmacy: tx-sender,
                medication-name: medication-name,
                original-text: original-text,
                original-language: original-language,
                created-date: block-height,
                active: true
            }
        )
        (var-set prescription-id-nonce new-id)
        (ok new-id)
    )
)

;; Register a certified translator
(define-public (register-translator
    (name (string-ascii 100))
    (languages (string-ascii 200))
    (certification (string-ascii 100)))
    (let
        (
            (new-id (+ (var-get translator-id-nonce) u1))
        )
        (asserts! (is-none (map-get? translator-principal-map { translator: tx-sender })) err-already-exists)
        (map-set translators
            { translator-id: new-id }
            {
                translator: tx-sender,
                name: name,
                languages: languages,
                certification: certification,
                registration-date: block-height,
                active: true
            }
        )
        (map-set translator-principal-map { translator: tx-sender } { translator-id: new-id })
        (var-set translator-id-nonce new-id)
        (ok new-id)
    )
)

;; Submit a translation request
(define-public (submit-translation-request
    (prescription-id uint)
    (target-language (string-ascii 20)))
    (let
        (
            (prescription (unwrap! (map-get? prescriptions { prescription-id: prescription-id }) err-not-found))
            (new-request-id (+ (var-get translation-request-nonce) u1))
        )
        (asserts! (get active prescription) err-invalid-status)
        (map-set translation-requests
            { request-id: new-request-id }
            {
                prescription-id: prescription-id,
                target-language: target-language,
                requester: tx-sender,
                request-date: block-height,
                assigned-translator: none,
                completed: false
            }
        )
        (var-set translation-request-nonce new-request-id)
        (ok new-request-id)
    )
)

;; Submit a translation
(define-public (submit-translation
    (prescription-id uint)
    (language-code (string-ascii 20))
    (translated-text (string-utf8 500)))
    (let
        (
            (prescription (unwrap! (map-get? prescriptions { prescription-id: prescription-id }) err-not-found))
            (translator-info (unwrap! (map-get? translator-principal-map { translator: tx-sender }) err-unauthorized))
        )
        (asserts! (get active prescription) err-invalid-status)
        (map-set translations
            { prescription-id: prescription-id, language-code: language-code }
            {
                translated-text: translated-text,
                translator-id: (get translator-id translator-info),
                submission-date: block-height,
                verification-date: none,
                verified-by: none,
                status: status-pending
            }
        )
        (ok true)
    )
)

;; Verify a translation (quality assurance)
(define-public (verify-translation
    (prescription-id uint)
    (language-code (string-ascii 20))
    (approved bool))
    (let
        (
            (translation (unwrap! (map-get? translations { prescription-id: prescription-id, language-code: language-code }) err-not-found))
        )
        (asserts! (is-contract-owner) err-owner-only)
        (asserts! (is-eq (get status translation) status-pending) err-invalid-status)
        (map-set translations
            { prescription-id: prescription-id, language-code: language-code }
            (merge translation {
                status: (if approved status-verified status-rejected),
                verification-date: (some block-height),
                verified-by: (some tx-sender)
            })
        )
        (ok approved)
    )
)

;; Set patient language preference
(define-public (set-patient-language
    (patient principal)
    (preferred-language (string-ascii 20))
    (comprehension-level uint))
    (begin
        (asserts! (or (is-contract-owner) (is-eq tx-sender patient)) err-unauthorized)
        (map-set patient-language-preferences
            { patient: patient }
            {
                preferred-language: preferred-language,
                assessment-date: block-height,
                comprehension-level: comprehension-level
            }
        )
        (ok true)
    )
)

;; Assess patient comprehension
(define-public (assess-comprehension
    (prescription-id uint)
    (patient principal)
    (understood bool)
    (notes (string-ascii 200)))
    (let
        (
            (prescription (unwrap! (map-get? prescriptions { prescription-id: prescription-id }) err-not-found))
        )
        (map-set comprehension-assessments
            { prescription-id: prescription-id, patient: patient }
            {
                assessment-date: block-height,
                understood: understood,
                pharmacist: tx-sender,
                notes: notes
            }
        )
        (ok true)
    )
)

;; Report a medication error related to language barriers
(define-public (report-error
    (prescription-id uint)
    (language (string-ascii 20))
    (error-type (string-ascii 100))
    (description (string-ascii 300)))
    (let
        (
            (new-error-id (+ (var-get error-report-nonce) u1))
            (prescription (unwrap! (map-get? prescriptions { prescription-id: prescription-id }) err-not-found))
        )
        (map-set error-reports
            { error-id: new-error-id }
            {
                prescription-id: prescription-id,
                language: language,
                error-type: error-type,
                description: description,
                reporter: tx-sender,
                report-date: block-height
            }
        )
        (var-set error-report-nonce new-error-id)
        (ok new-error-id)
    )
)

;; Assign translator to request (admin)
(define-public (assign-translator-to-request
    (request-id uint)
    (translator-id uint))
    (let
        (
            (request (unwrap! (map-get? translation-requests { request-id: request-id }) err-not-found))
            (translator (unwrap! (map-get? translators { translator-id: translator-id }) err-not-found))
        )
        (asserts! (is-contract-owner) err-owner-only)
        (asserts! (get active translator) err-invalid-status)
        (map-set translation-requests
            { request-id: request-id }
            (merge request { assigned-translator: (some translator-id) })
        )
        (ok true)
    )
)

;; Mark translation request as completed
(define-public (complete-translation-request (request-id uint))
    (let
        (
            (request (unwrap! (map-get? translation-requests { request-id: request-id }) err-not-found))
        )
        (asserts! (is-contract-owner) err-owner-only)
        (map-set translation-requests
            { request-id: request-id }
            (merge request { completed: true })
        )
        (ok true)
    )
)

;; Read-only functions

(define-read-only (get-prescription (prescription-id uint))
    (map-get? prescriptions { prescription-id: prescription-id })
)

(define-read-only (get-translation (prescription-id uint) (language-code (string-ascii 20)))
    (map-get? translations { prescription-id: prescription-id, language-code: language-code })
)

(define-read-only (get-translator (translator-id uint))
    (map-get? translators { translator-id: translator-id })
)

(define-read-only (get-translator-by-principal (translator principal))
    (map-get? translator-principal-map { translator: translator })
)

(define-read-only (get-patient-language (patient principal))
    (map-get? patient-language-preferences { patient: patient })
)

(define-read-only (get-translation-request (request-id uint))
    (map-get? translation-requests { request-id: request-id })
)

(define-read-only (get-comprehension-assessment (prescription-id uint) (patient principal))
    (map-get? comprehension-assessments { prescription-id: prescription-id, patient: patient })
)

(define-read-only (get-error-report (error-id uint))
    (map-get? error-reports { error-id: error-id })
)

(define-read-only (is-translation-verified (prescription-id uint) (language-code (string-ascii 20)))
    (match (map-get? translations { prescription-id: prescription-id, language-code: language-code })
        translation (ok (is-eq (get status translation) status-verified))
        err-not-found
    )
)

(define-read-only (get-prescription-nonce)
    (ok (var-get prescription-id-nonce))
)

(define-read-only (get-translator-nonce)
    (ok (var-get translator-id-nonce))
)

(define-read-only (get-translation-request-nonce)
    (ok (var-get translation-request-nonce))
)

(define-read-only (get-error-report-nonce)
    (ok (var-get error-report-nonce))
)

