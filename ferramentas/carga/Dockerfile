FROM golang:1.27.5-bookworm@sha256:d545147393d9f53226bb60624f0f53a6173493c9d3eb456ec800e15b9152036e AS build
WORKDIR /src
COPY go.mod ./
COPY *.go openapi.json ./
RUN CGO_ENABLED=0 GOTOOLCHAIN=local go build -trimpath -ldflags='-s -w' -o /out/api-carga .

FROM scratch
COPY --from=build /out/api-carga /api-carga
USER 65532:65532
EXPOSE 8080 9091
HEALTHCHECK --interval=15s --timeout=3s --start-period=5s --retries=3 CMD ["/api-carga", "--healthcheck"]
ENTRYPOINT ["/api-carga"]
