export default {
  skipTrailingSlashRedirect: true,
  serverExternalPackages: ["pg", "sharp"],
  outputFileTracingIncludes: {
    "/\\[\\[\\.\\.\\.path\\]\\]": [
      "./flutter_app/build/web/**/*",
      "./assets/cinematic-background.jpg",
    ],
  },
};
