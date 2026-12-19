def archiveBenchmarkReports() {
    archiveArtifacts artifacts: "ci-runs/${env.BUILD_NUMBER}/**/pair.json,ci-runs/${env.BUILD_NUMBER}/**/timing.json,ci-runs/${env.BUILD_NUMBER}/**/tests.json,ci-runs/${env.BUILD_NUMBER}/**/executions.json,ci-runs/${env.BUILD_NUMBER}/**/memory-*.txt,ci-runs/${env.BUILD_NUMBER}/**/xcresulttool-error.txt,ci-runs/${env.BUILD_NUMBER}/**/xcode.log,ci-runs/${env.BUILD_NUMBER}/**/result.xcresult/**",
                     excludes: '**/DerivedData/**',
                     allowEmptyArchive: true
}

pipeline {
    agent none

    options {
        skipDefaultCheckout()
        disableConcurrentBuilds()
        buildDiscarder(logRotator(numToKeepStr: '10'))
    }

    parameters {
        choice(name: 'BENCHMARK_MODE', choices: ['qualification', 'serial', 'independent', 'split'], description: 'Use a prepared agent or run one two-job matrix trial.')
        string(name: 'PEER_SSH_ALIAS', defaultValue: '', description: 'Host-key-verified SSH alias for the second guest.')
        string(name: 'ORKA_NODE', defaultValue: '', description: 'Physical node targeted for the trial.')
        string(name: 'ORKA_IMAGE', defaultValue: '', description: 'Exact image used by the benchmark guests.')
        string(name: 'ORKA_NAMESPACE', defaultValue: '', description: 'Namespace for the image cache lookup. Blank uses the CLI default.')
        string(name: 'PRIMARY_CPU', defaultValue: '', description: 'Expected primary guest vCPUs.')
        string(name: 'PRIMARY_MEMORY_GIB', defaultValue: '', description: 'Expected primary guest memory in GiB.')
        string(name: 'PEER_CPU', defaultValue: '', description: 'Expected peer guest vCPUs.')
        string(name: 'PEER_MEMORY_GIB', defaultValue: '', description: 'Expected peer guest memory in GiB.')
        string(name: 'MAC_AGENT_LABEL', defaultValue: '', description: 'Exact label for the approved Apple silicon macOS agent.')
        string(name: 'SIMULATOR_UDID', defaultValue: '', description: 'UDID of the benchmark simulator on that agent.')
        booleanParam(name: 'SPLIT_UI', defaultValue: false, description: 'Run UI tests on a separate macOS agent.')
        string(name: 'UI_AGENT_LABEL', defaultValue: '', description: 'Exact label for the UI VM when SPLIT_UI is enabled.')
        string(name: 'UI_SIMULATOR_UDID', defaultValue: '', description: 'Dedicated simulator on the UI agent or matrix peer.')
        string(name: 'UI_ITERATIONS', defaultValue: '1', description: 'Use 1 for qualification or 5 for 150 UI executions.')
        string(name: 'UI_WORKERS', defaultValue: '1', description: 'Keep fixed across compared runs.')
    }

    environment {
        BENCH_JOB = "ci-runs/${BUILD_NUMBER}"
        BENCH_ITERATIONS = "${params.UI_ITERATIONS}"
        BENCH_WORKERS = "${params.UI_WORKERS}"
    }

    stages {
        stage('Validate configuration') {
            steps {
                script {
                    if (!(params.MAC_AGENT_LABEL ==~ /[A-Za-z0-9_.-]+/)) {
                        error('Set MAC_AGENT_LABEL to the verified macOS agent label.')
                    }
                    if (!(params.SIMULATOR_UDID ==~ /(?i)[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}/)) {
                        error('Set SIMULATOR_UDID to the dedicated simulator on the selected agent.')
                    }
                    if (params.BENCHMARK_MODE == 'qualification' && params.SPLIT_UI && (!(params.UI_AGENT_LABEL ==~ /[A-Za-z0-9_.-]+/) ||
                        !(params.UI_SIMULATOR_UDID ==~ /(?i)[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}/))) {
                        error('Set UI_AGENT_LABEL and UI_SIMULATOR_UDID for the separate UI agent.')
                    }
                    if (!(params.UI_ITERATIONS ==~ /[1-9][0-9]*/) ||
                        !(params.UI_WORKERS ==~ /[1-9][0-9]*/)) {
                        error('UI_ITERATIONS and UI_WORKERS must be positive integers.')
                    }
                }
            }
        }

        stage('Matrix trial') {
            when {
                beforeAgent true
                expression { params.BENCHMARK_MODE != 'qualification' }
            }
            agent { label "${params.MAC_AGENT_LABEL}" }
            options { timeout(time: 4, unit: 'HOURS') }
            steps {
                checkout scm
                sh 'ci/run-matrix'
            }
            post {
                always { archiveBenchmarkReports() }
            }
        }

        stage('Mac benchmark') {
            when {
                beforeAgent true
                expression { params.BENCHMARK_MODE == 'qualification' }
            }
            agent { label "${params.MAC_AGENT_LABEL}" }
            options { timeout(time: 4, unit: 'HOURS') }
            environment { BENCH_SIM = "${params.SIMULATOR_UDID}" }

            stages {
                stage('Checkout and preflight') {
                    steps {
                        checkout scm
                        script { env.BENCH_BUILD_NODE = env.NODE_NAME }
                        sh 'ci/run-stage fetch'
                    }
                }
                stage('Native Xcode build') {
                    steps { sh 'ci/run-stage build' }
                }
                stage('Build simulator fixture') {
                    steps { sh 'ci/run-stage fixture' }
                }
                stage('Boot simulator') {
                    steps { sh 'ci/run-stage boot' }
                }
                stage('Unit tests') {
                    steps { sh 'ci/run-stage unit' }
                }
                stage('UI tests on build agent') {
                    when { expression { !params.SPLIT_UI } }
                    steps { sh 'ci/run-stage ui' }
                }
                stage('Stash UI products') {
                    when { expression { params.SPLIT_UI } }
                    steps {
                        sh 'ci/run-stage pack-ui'
                        stash name: 'ui-products', includes: "${env.BENCH_JOB}/ui-products.tar"
                    }
                }
            }

            post {
                always {
                    archiveBenchmarkReports()
                }
                cleanup {
                    sh 'if [ -x ci/run-stage ]; then ci/run-stage cleanup; fi'
                }
            }
        }

        stage('UI tests on separate agent') {
            when {
                beforeAgent true
                expression { params.BENCHMARK_MODE == 'qualification' && params.SPLIT_UI }
            }
            agent { label "${params.UI_AGENT_LABEL}" }
            options { timeout(time: 4, unit: 'HOURS') }
            environment { BENCH_SIM = "${params.UI_SIMULATOR_UDID}" }
            steps {
                script {
                    if (env.NODE_NAME == env.BENCH_BUILD_NODE) {
                        error('SPLIT_UI requires a different Jenkins agent from the build agent.')
                    }
                }
                checkout scm
                sh 'ci/run-stage preflight'
                unstash 'ui-products'
                sh 'ci/run-stage unpack-ui'
                sh 'ci/run-stage boot'
                sh 'ci/run-stage ui'
            }
            post {
                always { archiveBenchmarkReports() }
                cleanup {
                    sh 'if [ -x ci/run-stage ]; then ci/run-stage cleanup; fi'
                }
            }
        }
    }
}
