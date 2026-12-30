# frozen_string_literal: true

require_relative 'assessment_metro_jvm_observer'

module Maintenance
  class AssessmentMetroBouncyCastle < AssessmentMetroJvmObserver
    CONTROL = 'scripts/maintenance/MobiBouncyRuntimeObserver.java'
    LIBRARY = 'Bouncy Castle'
    KEY = 'bouncy_castle'
    SLUG = 'bouncy'
    PROVIDER = 'org.bouncycastle.jce.provider.BouncyCastleProvider'
    FINDINGS = {
      'GHSA-574f-3g2m-x479' => %w[org.bouncycastle.crypto.modes.G3413CTRBlockCipher org.bouncycastle.jcajce.provider.symmetric.GOST3412_2015$GCTR],
      'GHSA-9pwp-9qqc-pr26' => %w[org.bouncycastle.asn1.x509.PKIXNameConstraintValidator org.bouncycastle.jce.provider.PKIXNameConstraintValidator
        org.bouncycastle.jce.provider.PKIXCertPathValidatorSpi org.bouncycastle.jce.provider.PKIXCertPathValidatorSpi_8]
    }.freeze
    JAR_NAME = /\A(?:instrumented-)?bcprov-jdk18on-1\.(?:79|85|86)\.jar\z/
    WATCHES = FINDINGS.values.flatten.to_h { |name| [name, ''] }.merge(
      PROVIDER => 'getService', 'org.bouncycastle.jcajce.provider.digest.SHA256$Digest' => '',
      'org.bouncycastle.jcajce.provider.digest.BCMessageDigest' => '', 'sun.security.provider.certpath.PKIXCertPathValidator' => '').freeze

    def control_source
      path = File.join(@source.root, CONTROL)
      AssessmentPacket.reference!(path, @source.files.fetch(CONTROL).fetch('sha256'))
      path
    end

    def positive(attempt, files, provider)
      super
      output = File.join(attempt, 'bouncy-positive')
      Dir.mkdir(output, 0o700)
      jar = File.join(@workspace, 'bootstrap', "kotlin-cli-#{VERSION}", 'extra/jars/bcprov-jdk18on-1.79.jar')
      expected_identity('baseline', jar)
      args = ['/usr/bin/sandbox-exec', '-f', files.fetch('profile'), File.join(@java, 'bin/java'),
        *observer_options(File.basename(attempt), output, files.fetch('tmp')), '-cp', jar, control_source]
      status = Maintenance.run(args, cwd: output, env: {}, log: File.join(attempt, 'bouncy-positive.log'), timeout: deadline(provider, 30))
      raise Failure, 'Bouncy Castle benign provider positive control failed' unless status.success?
    end

    def verified_positive(attempt)
      captures = runtime_capture('baseline', attempt, 'bouncy-positive')
      log = File.join(attempt, 'bouncy-positive.log')
      body = AssessmentPublicationQueue.read_range_file(log, 16 * 1024)
      unless captures.one? && body.lines.any? { |line| line.strip == 'mobi-bouncy-control:BC' } &&
             captures.first.fetch('classes').any? { |row| row.values_at('name', 'archive') == [PROVIDER, 'bcprov-jdk18on-1.79.jar'] } &&
             captures.first.fetch('methods').any? { |row| row.values_at('name', 'method') == ['org.bouncycastle.jcajce.provider.digest.BCMessageDigest', 'engineDigest'] }
        raise Failure, 'Bouncy Castle positive control did not bind the ordinary digest call to provider 1.79'
      end
      captures.first.merge('log_sha256' => Maintenance.file_sha(log))
    end

  end
end
