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
}

// file_picker 8.3.7 hardcodes compileSdk 34 in its own build.gradle, while
// flutter_plugin_android_lifecycle requires consumers to compile against
// API 36+ (':file_picker:checkReleaseAarMetadata' failure). Force every
// Android subproject (app + plugins) to compileSdk 36.
subprojects {
    afterEvaluate { project ->
        val androidExtension = project.extensions.findByName("android")
        if (androidExtension != null) {
            try {
                androidExtension.javaClass
                    .getMethod("setCompileSdkVersion", Integer::class.java)
                    .invoke(androidExtension, 36)
            } catch (ignored: NoSuchMethodException) {
                androidExtension.javaClass
                    .getMethod("setCompileSdk", Integer::class.java)
                    .invoke(androidExtension, 36)
            }
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
