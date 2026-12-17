// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MeetingScribe",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "MeetingScribe", targets: ["MeetingScribe"])
    ],
    targets: [
        // 领域层：数据模型、规则包、引擎协议 + Mock 实现。
        // **这一层不依赖任何后端** —— 真实模型调用是协议的另一份实现。
        .target(
            name: "MeetingCore",
            resources: [.copy("Resources/rules")]
        ),
        // 界面层：只依赖 MeetingCore，不碰网络。
        .target(
            name: "MeetingUI",
            dependencies: ["MeetingCore"]
        ),
        .executableTarget(
            name: "MeetingScribe",
            dependencies: ["MeetingCore", "MeetingUI"]
        ),
        // 离屏渲染工具：出界面快照，用来肉眼对比改版前后。
        .executableTarget(
            name: "shot",
            dependencies: ["MeetingCore", "MeetingUI"],
            path: "Tools",
            sources: ["shot.swift"]
        ),
        .testTarget(
            name: "MeetingCoreTests",
            dependencies: ["MeetingCore", "MeetingUI"]
        ),
    ]
)
