allprojects {
    repositories {
        google()
        mavenCentral()
        maven { url = uri("https://jitpack.io") }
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

// Some plugins still target Java 8. Match their Java and Kotlin bytecode.
subprojects {
    pluginManager.withPlugin("com.android.library") {
        extensions.getByType<com.android.build.api.variant.LibraryAndroidComponentsExtension>()
            .finalizeDsl { library ->
                // file_picker still declares API 34 but its lifecycle dependency needs 36+.
                if ((library.compileSdk ?: 0) < 37 && library.compileSdkPreview == null) {
                    library.compileSdk {
                        version = release(37) { minorApiLevel = 2 }
                    }
                }
                library.compileOptions.sourceCompatibility = JavaVersion.VERSION_17
                library.compileOptions.targetCompatibility = JavaVersion.VERSION_17
            }
        tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinJvmCompile>().configureEach {
            compilerOptions.jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
