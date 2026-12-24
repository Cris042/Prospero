FROM golang:1.27.5-bookworm@sha256:d545147393d9f53226bb60624f0f53a6173493c9d3eb456ec800e15b9152036e AS build
WORKDIR /src
COPY go.mod ./
COPY *.go ./
RUN rm -f *_test.go && CGO_ENABLED=0 GOTOOLCHAIN=local go build -trimpath -ldflags='-s -w' -o /out/robo-formador .

FROM scratch
COPY --from=build /out/robo-formador /robo-formador
USER 65532:65532
HEALTHCHECK --interval=15s --timeout=3s --start-period=5s --retries=3 CMD ["/robo-formador", "--healthcheck"]
ENTRYPOINT ["/robo-formador"]
