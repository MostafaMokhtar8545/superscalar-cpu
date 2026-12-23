// Teaching FP subset: binary32 encodings, round toward zero, flush subnormals
// to +0, saturate overflow to signed maximum finite. No NaNs/Inf inputs.
// Addition uses an exact common 2^-149 scale (area-heavy but synthesizable).
module fp_alu (
    input wire multiply,
    input wire [31:0] a, b,
    output reg [31:0] result,
    output wire invalid_input
);
    reg [277:0] magnitude_a, magnitude_b, magnitude;
    reg [23:0] mantissa_a, mantissa_b, mantissa_out;
    reg [47:0] product;
    reg sign_out;
    integer highest, exponent_out, k;
    assign invalid_input = (&a[30:23]) || (&b[30:23]);
    always @* begin
        magnitude_a = 0; magnitude_b = 0; magnitude = 0;
        mantissa_a = 0; mantissa_b = 0; mantissa_out = 0;
        product = 0; sign_out = 0; highest = -1; exponent_out = 0;
        result = 0;
        if (a[30:23] != 0) mantissa_a = {1'b1, a[22:0]};
        if (b[30:23] != 0) mantissa_b = {1'b1, b[22:0]};
        if (multiply) begin
            product = mantissa_a * mantissa_b;
            sign_out = a[31] ^ b[31];
            if (product != 0) begin
                if (product[47]) begin
                    mantissa_out = product[47:24];
                    exponent_out = {24'b0,a[30:23]} + {24'b0,b[30:23]} - 126;
                end else begin
                    mantissa_out = product[46:23];
                    exponent_out = {24'b0,a[30:23]} + {24'b0,b[30:23]} - 127;
                end
                if (exponent_out >= 255) result = {sign_out, 8'hfe, 23'h7fffff};
                else if (exponent_out > 0)
                    result = {sign_out, exponent_out[7:0], mantissa_out[22:0]};
            end
        end else begin
            magnitude_a = {{254{1'b0}}, mantissa_a};
            magnitude_b = {{254{1'b0}}, mantissa_b};
            if (a[30:23] != 0) magnitude_a = magnitude_a << (a[30:23] - 1);
            if (b[30:23] != 0) magnitude_b = magnitude_b << (b[30:23] - 1);
            if (a[31] == b[31]) begin
                magnitude = magnitude_a + magnitude_b;
                sign_out = a[31];
            end else if (magnitude_a >= magnitude_b) begin
                magnitude = magnitude_a - magnitude_b;
                sign_out = a[31];
            end else begin
                magnitude = magnitude_b - magnitude_a;
                sign_out = b[31];
            end
            for (k = 0; k < 278; k = k + 1)
                if (magnitude[k]) highest = k;
            exponent_out = highest - 22;
            if (exponent_out >= 255) result = {sign_out, 8'hfe, 23'h7fffff};
            else if (exponent_out > 0) begin
                mantissa_out = magnitude >> (highest - 23);
                result = {sign_out, exponent_out[7:0], mantissa_out[22:0]};
            end
        end
    end
endmodule
