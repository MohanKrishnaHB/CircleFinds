allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")

    // Some plugins (e.g. receive_sharing_intent) don't pin their own
    // Java/Kotlin JVM target, and pick up inconsistent defaults (Java 1.8 vs
    // Kotlin 21) from whatever JDK Gradle runs under, which fails with
    // "Inconsistent JVM-target compatibility". Force every plugin subproject
    // to the same target :app's own build.gradle.kts already uses. Skip :app
    // itself — evaluationDependsOn(":app") above is self-referential when
    // this closure runs for :app, which forces :app to fully evaluate right
    // there, so a later afterEvaluate registered on it in the same pass fails
    // with "already evaluated". :app doesn't need this fix anyway; it already
    // sets sourceCompatibility/targetCompatibility/jvmTarget = 17 directly.
    if (project.name != "app") {
        afterEvaluate {
            extensions.findByType(com.android.build.gradle.BaseExtension::class.java)?.apply {
                compileOptions {
                    sourceCompatibility = JavaVersion.VERSION_17
                    targetCompatibility = JavaVersion.VERSION_17
                }
            }
            tasks.withType(org.jetbrains.kotlin.gradle.tasks.KotlinCompile::class.java).configureEach {
                kotlinOptions {
                    jvmTarget = "17"
                }
            }
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
